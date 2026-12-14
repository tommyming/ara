import CoreGraphics
import Foundation

/// Immutable, value-type binary split tree powering an Ara workspace.
///
/// All mutations return a new `SplitTree` without modifying the original,
/// making undo/redo, testing, and layout persistence deterministic and safe.
public struct SplitTree<Pane: Identifiable & Hashable & Sendable>: Equatable, Sendable where Pane.ID: Sendable {
    /// The root node of the split tree, or `nil` if the workspace is empty.
    public var root: SplitNode<Pane>?

    /// Safety bounds for ratios stored in the model layer.
    public static var modelRatioRange: ClosedRange<CGFloat> { 0.01...0.99 }

    /// Creates an empty split tree.
    public init(root: SplitNode<Pane>? = nil) {
        self.root = root
    }

    /// Creates a split tree containing a single initial leaf pane.
    public init(pane: Pane) {
        self.root = .leaf(pane)
    }

    /// Whether the tree has no panes.
    public var isEmpty: Bool {
        root == nil
    }

    /// All leaf panes in deterministic depth-first order.
    public var leaves: [Pane] {
        root?.leaves ?? []
    }

    /// Total count of leaf panes.
    public var leafCount: Int {
        root?.leafCount ?? 0
    }

    /// All split IDs in depth-first pre-order.
    public var splitIDs: [SplitID] {
        root?.splitIDs ?? []
    }

    /// Returns whether a pane with the given identifier exists in the tree.
    public func contains(paneID: Pane.ID) -> Bool {
        root?.contains(paneID: paneID) ?? false
    }

    /// Finds a pane by identifier.
    public func pane(withID paneID: Pane.ID) -> Pane? {
        root?.pane(withID: paneID)
    }

    /// Returns the ratio for a split node, if it exists.
    public func ratio(for splitID: SplitID) -> CGFloat? {
        root?.ratio(for: splitID)
    }

    /// Splits the leaf pane identified by `paneID` along `direction`, inserting `newPane`.
    ///
    /// - Parameters:
    ///   - paneID: Existing leaf pane to split.
    ///   - direction: Side of `paneID` where `newPane` is placed.
    ///   - newPane: New pane to insert. Ignored if a pane with the same `id` already exists.
    ///   - ratio: Ratio allocated to the `first` child of the new split (default `0.5`).
    ///   - splitID: Identifier for the created split node.
    /// - Returns: A new tree with the split applied, or `self` if `paneID` was not found or `newPane.id` already exists.
    public func split(
        paneID: Pane.ID,
        direction: SplitDirection,
        newPane: Pane,
        ratio: CGFloat = 0.5,
        splitID: SplitID = SplitID()
    ) -> SplitTree<Pane> {
        guard let root else { return self }
        guard !contains(paneID: newPane.id), contains(paneID: paneID), !splitIDs.contains(splitID) else {
            return self
        }

        let clampedRatio = Self.clampModelRatio(ratio)
        let updatedRoot = Self.splitting(
            node: root,
            targetPaneID: paneID,
            direction: direction,
            newPane: newPane,
            ratio: clampedRatio,
            splitID: splitID
        )
        return SplitTree(root: updatedRoot)
    }

    /// Removes the leaf pane identified by `paneID` and collapses its parent split by promoting its sibling.
    public func close(paneID: Pane.ID) -> SplitTree<Pane> {
        guard let root, contains(paneID: paneID) else { return self }
        return SplitTree(root: Self.closing(node: root, targetPaneID: paneID))
    }

    /// Updates the split ratio for `splitID`.
    public func setRatio(_ ratio: CGFloat, for splitID: SplitID) -> SplitTree<Pane> {
        guard let root else { return self }
        let clampedRatio = Self.clampModelRatio(ratio)
        return SplitTree(root: Self.updatingRatio(in: root, splitID: splitID, ratio: clampedRatio))
    }

    /// Equalizes all splits recursively so sibling subtrees along each axis receive proportional space.
    ///
    /// For example, three panes split horizontally yield ratios `1/3` and `1/2` (giving each pane 33.3% width).
    public func equalize() -> SplitTree<Pane> {
        guard let root else { return self }
        return SplitTree(root: Self.equalizing(node: root))
    }

    /// Swaps two leaf panes in place while preserving tree structure and split ratios.
    public func swap(_ firstPaneID: Pane.ID, _ secondPaneID: Pane.ID) -> SplitTree<Pane> {
        guard firstPaneID != secondPaneID,
              let root,
              let firstPane = pane(withID: firstPaneID),
              let secondPane = pane(withID: secondPaneID) else {
            return self
        }
        let updated = Self.swapping(
            in: root,
            firstID: firstPaneID,
            firstPane: firstPane,
            secondID: secondPaneID,
            secondPane: secondPane
        )
        return SplitTree(root: updated)
    }

    /// Atomically relocates a pane according to a drag-and-drop `AraDropTarget`.
    ///
    /// - Parameters:
    ///   - paneID: Pane to move.
    ///   - target: Destination drop target (`.swap`, `.split`, or `.workspaceEdge`).
    ///   - ratio: Fraction of the new split allocated to the moved pane (defaults to `0.5`).
    ///   - splitID: Split identifier for any newly created split node.
    public func move(
        paneID: Pane.ID,
        to target: AraDropTarget<Pane.ID>,
        ratio: CGFloat = 0.5,
        splitID: SplitID = SplitID()
    ) -> SplitTree<Pane> {
        guard let sourcePane = pane(withID: paneID) else { return self }

        switch target {
        case .swap(let targetPaneID):
            return swap(paneID, targetPaneID)

        case .split(let targetPaneID, let direction):
            guard paneID != targetPaneID, contains(paneID: targetPaneID) else {
                return self
            }
            let withoutSource = close(paneID: paneID)
            guard !withoutSource.splitIDs.contains(splitID) else {
                return self
            }
            let clamped = Self.clampModelRatio(ratio)
            let splitRatio = direction.insertsFirst ? clamped : Self.clampModelRatio(1 - clamped)
            return withoutSource.split(
                paneID: targetPaneID,
                direction: direction,
                newPane: sourcePane,
                ratio: splitRatio,
                splitID: splitID
            )

        case .workspaceEdge(let direction):
            guard leafCount >= 2 else { return self }
            let withoutSource = close(paneID: paneID)
            guard let remainingRoot = withoutSource.root, !withoutSource.splitIDs.contains(splitID) else {
                return self
            }

            let clamped = Self.clampModelRatio(ratio)
            let newNode: SplitNode<Pane>
            if direction.insertsFirst {
                newNode = .split(
                    id: splitID,
                    axis: direction.axis,
                    ratio: clamped,
                    first: .leaf(sourcePane),
                    second: remainingRoot
                )
            } else {
                newNode = .split(
                    id: splitID,
                    axis: direction.axis,
                    ratio: Self.clampModelRatio(1 - clamped),
                    first: remainingRoot,
                    second: .leaf(sourcePane)
                )
            }
            return SplitTree(root: newNode)
        }
    }

    /// Replaces the payload of an existing leaf matching `updatedPane.id`.
    public func updatePane(_ updatedPane: Pane) -> SplitTree<Pane> {
        guard let root, contains(paneID: updatedPane.id) else { return self }
        return SplitTree(root: Self.updatingPane(in: root, updatedPane: updatedPane))
    }

    /// Returns a tree with every split node reoriented along `axis`, preserving all split IDs, ratios, and leaf order.
    public func reoriented(to axis: SplitAxis) -> SplitTree<Pane> {
        guard let root else { return self }
        return SplitTree(root: root.reoriented(to: axis))
    }

    // MARK: - Recursive Tree Helpers

    internal static func clampModelRatio(_ ratio: CGFloat) -> CGFloat {
        guard ratio.isFinite else { return 0.5 }
        return min(max(ratio, modelRatioRange.lowerBound), modelRatioRange.upperBound)
    }

    private static func splitting(
        node: SplitNode<Pane>,
        targetPaneID: Pane.ID,
        direction: SplitDirection,
        newPane: Pane,
        ratio: CGFloat,
        splitID: SplitID
    ) -> SplitNode<Pane> {
        switch node {
        case .leaf(let existing):
            guard existing.id == targetPaneID else { return node }
            let newLeaf = SplitNode<Pane>.leaf(newPane)
            if direction.insertsFirst {
                return .split(
                    id: splitID,
                    axis: direction.axis,
                    ratio: ratio,
                    first: newLeaf,
                    second: node
                )
            } else {
                return .split(
                    id: splitID,
                    axis: direction.axis,
                    ratio: ratio,
                    first: node,
                    second: newLeaf
                )
            }

        case .split(let id, let axis, let existingRatio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: existingRatio,
                first: splitting(
                    node: first,
                    targetPaneID: targetPaneID,
                    direction: direction,
                    newPane: newPane,
                    ratio: ratio,
                    splitID: splitID
                ),
                second: splitting(
                    node: second,
                    targetPaneID: targetPaneID,
                    direction: direction,
                    newPane: newPane,
                    ratio: ratio,
                    splitID: splitID
                )
            )
        }
    }

    private static func closing(
        node: SplitNode<Pane>,
        targetPaneID: Pane.ID
    ) -> SplitNode<Pane>? {
        switch node {
        case .leaf(let pane):
            return pane.id == targetPaneID ? nil : node

        case .split(let id, let axis, let ratio, let first, let second):
            let updatedFirst = closing(node: first, targetPaneID: targetPaneID)
            let updatedSecond = closing(node: second, targetPaneID: targetPaneID)

            switch (updatedFirst, updatedSecond) {
            case (nil, nil):
                return nil
            case (let surviving?, nil):
                return surviving
            case (nil, let surviving?):
                return surviving
            case (let newFirst?, let newSecond?):
                return .split(
                    id: id,
                    axis: axis,
                    ratio: ratio,
                    first: newFirst,
                    second: newSecond
                )
            }
        }
    }

    private static func updatingRatio(
        in node: SplitNode<Pane>,
        splitID: SplitID,
        ratio: CGFloat
    ) -> SplitNode<Pane> {
        switch node {
        case .leaf:
            return node
        case .split(let id, let axis, let existingRatio, let first, let second):
            if id == splitID {
                return .split(id: id, axis: axis, ratio: ratio, first: first, second: second)
            }
            return .split(
                id: id,
                axis: axis,
                ratio: existingRatio,
                first: updatingRatio(in: first, splitID: splitID, ratio: ratio),
                second: updatingRatio(in: second, splitID: splitID, ratio: ratio)
            )
        }
    }

    private static func equalizing(node: SplitNode<Pane>) -> SplitNode<Pane> {
        switch node {
        case .leaf:
            return node
        case .split(let id, let axis, _, let first, let second):
            let firstWeight = CGFloat(first.axisWeight(along: axis))
            let secondWeight = CGFloat(second.axisWeight(along: axis))
            let totalWeight = max(firstWeight + secondWeight, 1)
            let equalRatio = clampModelRatio(firstWeight / totalWeight)
            return .split(
                id: id,
                axis: axis,
                ratio: equalRatio,
                first: equalizing(node: first),
                second: equalizing(node: second)
            )
        }
    }

    private static func swapping(
        in node: SplitNode<Pane>,
        firstID: Pane.ID,
        firstPane: Pane,
        secondID: Pane.ID,
        secondPane: Pane
    ) -> SplitNode<Pane> {
        switch node {
        case .leaf(let pane):
            if pane.id == firstID {
                return .leaf(secondPane)
            } else if pane.id == secondID {
                return .leaf(firstPane)
            } else {
                return node
            }
        case .split(let id, let axis, let ratio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: swapping(
                    in: first,
                    firstID: firstID,
                    firstPane: firstPane,
                    secondID: secondID,
                    secondPane: secondPane
                ),
                second: swapping(
                    in: second,
                    firstID: firstID,
                    firstPane: firstPane,
                    secondID: secondID,
                    secondPane: secondPane
                )
            )
        }
    }

    private static func updatingPane(
        in node: SplitNode<Pane>,
        updatedPane: Pane
    ) -> SplitNode<Pane> {
        switch node {
        case .leaf(let pane):
            return pane.id == updatedPane.id ? .leaf(updatedPane) : node
        case .split(let id, let axis, let ratio, let first, let second):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: updatingPane(in: first, updatedPane: updatedPane),
                second: updatingPane(in: second, updatedPane: updatedPane)
            )
        }
    }
}

extension SplitTree: Codable where Pane: Codable {
    private enum CodingKeys: String, CodingKey {
        case root
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedRoot = try container.decodeIfPresent(SplitNode<Pane>.self, forKey: .root)
        if let decodedRoot {
            let leaves = decodedRoot.leaves
            guard Set(leaves.map(\.id)).count == leaves.count else {
                throw DecodingError.dataCorruptedError(
                    forKey: .root,
                    in: container,
                    debugDescription: "SplitTree contains duplicate pane identifiers."
                )
            }
            let splitIDs = decodedRoot.splitIDs
            guard Set(splitIDs).count == splitIDs.count else {
                throw DecodingError.dataCorruptedError(
                    forKey: .root,
                    in: container,
                    debugDescription: "SplitTree contains duplicate split identifiers."
                )
            }
        }
        self.root = decodedRoot
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(root, forKey: .root)
    }
}
