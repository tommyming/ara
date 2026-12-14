import CoreGraphics
import Foundation

/// Stable identifier for a split node inside a `SplitTree`.
public struct SplitID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue.uuidString
    }
}

/// Recursive binary tree node representing either a leaf pane or a two-way split.
public indirect enum SplitNode<Pane: Identifiable & Hashable & Sendable>: Equatable, Sendable where Pane.ID: Sendable {
    case leaf(Pane)
    case split(
        id: SplitID,
        axis: SplitAxis,
        ratio: CGFloat,
        first: SplitNode<Pane>,
        second: SplitNode<Pane>
    )

    /// All leaf panes in deterministic depth-first order (first before second).
    public var leaves: [Pane] {
        switch self {
        case .leaf(let pane):
            return [pane]
        case .split(_, _, _, let first, let second):
            return first.leaves + second.leaves
        }
    }

    /// Total number of leaf panes in this subtree.
    public var leafCount: Int {
        switch self {
        case .leaf:
            return 1
        case .split(_, _, _, let first, let second):
            return first.leafCount + second.leafCount
        }
    }

    /// All split identifiers in depth-first pre-order.
    public var splitIDs: [SplitID] {
        switch self {
        case .leaf:
            return []
        case .split(let id, _, _, let first, let second):
            return [id] + first.splitIDs + second.splitIDs
        }
    }

    /// Returns whether this subtree contains a leaf with the given identifier.
    public func contains(paneID: Pane.ID) -> Bool {
        switch self {
        case .leaf(let pane):
            return pane.id == paneID
        case .split(_, _, _, let first, let second):
            return first.contains(paneID: paneID) || second.contains(paneID: paneID)
        }
    }

    /// Finds a leaf pane by identifier.
    public func pane(withID paneID: Pane.ID) -> Pane? {
        switch self {
        case .leaf(let pane):
            return pane.id == paneID ? pane : nil
        case .split(_, _, _, let first, let second):
            return first.pane(withID: paneID) ?? second.pane(withID: paneID)
        }
    }

    /// Returns the stored split ratio for the given split identifier, if present.
    public func ratio(for splitID: SplitID) -> CGFloat? {
        switch self {
        case .leaf:
            return nil
        case .split(let id, _, let ratio, let first, let second):
            if id == splitID {
                return ratio
            }
            return first.ratio(for: splitID) ?? second.ratio(for: splitID)
        }
    }

    /// Weight of this subtree along the specified axis (number of leaf bands along `axis`).
    /// Used by `equalize()` so nested splits along the same axis distribute equal screen space.
    internal func axisWeight(along axis: SplitAxis) -> Int {
        switch self {
        case .leaf:
            return 1
        case .split(_, let nodeAxis, _, let first, let second):
            if nodeAxis == axis {
                return first.axisWeight(along: axis) + second.axisWeight(along: axis)
            } else {
                return max(first.axisWeight(along: axis), second.axisWeight(along: axis))
            }
        }
    }

    /// Returns a copy of this subtree with every split node oriented along `axis`,
    /// preserving all split identifiers, ratios, and leaf order.
    internal func reoriented(to axis: SplitAxis) -> SplitNode<Pane> {
        switch self {
        case .leaf:
            return self
        case .split(let id, _, let ratio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: first.reoriented(to: axis),
                second: second.reoriented(to: axis)
            )
        }
    }
}

extension SplitNode: Codable where Pane: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case pane
        case id
        case axis
        case ratio
        case first
        case second
    }

    private enum NodeKind: String, Codable {
        case leaf
        case split
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(NodeKind.self, forKey: .type)
        switch kind {
        case .leaf:
            let pane = try container.decode(Pane.self, forKey: .pane)
            self = .leaf(pane)
        case .split:
            let id = try container.decode(SplitID.self, forKey: .id)
            let axis = try container.decode(SplitAxis.self, forKey: .axis)
            let rawRatio = try container.decode(CGFloat.self, forKey: .ratio)
            let ratio = SplitTree<Pane>.clampModelRatio(rawRatio)
            let first = try container.decode(SplitNode<Pane>.self, forKey: .first)
            let second = try container.decode(SplitNode<Pane>.self, forKey: .second)
            self = .split(id: id, axis: axis, ratio: ratio, first: first, second: second)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .leaf(let pane):
            try container.encode(NodeKind.leaf, forKey: .type)
            try container.encode(pane, forKey: .pane)
        case .split(let id, let axis, let ratio, let first, let second):
            try container.encode(NodeKind.split, forKey: .type)
            try container.encode(id, forKey: .id)
            try container.encode(axis, forKey: .axis)
            try container.encode(ratio, forKey: .ratio)
            try container.encode(first, forKey: .first)
            try container.encode(second, forKey: .second)
        }
    }
}
