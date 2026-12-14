import Foundation

/// The layout axis along which a split divides its two child regions.
public enum SplitAxis: String, Codable, Hashable, Sendable, CaseIterable {
    /// Children are arranged side-by-side (leading to trailing) with a vertical divider.
    case horizontal
    /// Children are arranged top-to-bottom with a horizontal divider.
    case vertical

    /// The perpendicular axis.
    public var perpendicular: SplitAxis {
        switch self {
        case .horizontal: .vertical
        case .vertical: .horizontal
        }
    }
}

/// The side of an existing pane or workspace where a new or moved pane should be inserted.
public enum SplitDirection: String, Codable, Hashable, Sendable, CaseIterable {
    case leading
    case trailing
    case top
    case bottom

    /// The axis produced by splitting in this direction.
    public var axis: SplitAxis {
        switch self {
        case .leading, .trailing: .horizontal
        case .top, .bottom: .vertical
        }
    }

    /// Whether the inserted pane becomes the `first` child of the new split node.
    public var insertsFirst: Bool {
        switch self {
        case .leading, .top: true
        case .trailing, .bottom: false
        }
    }
}

/// Cardinal direction for geometric spatial focus navigation between panes.
public enum FocusDirection: String, Codable, Hashable, Sendable, CaseIterable {
    case up
    case down
    case left
    case right
}

/// Constrains which split axes and directional docks are permitted in a workspace.
public enum AraAllowedSplitAxes: String, Codable, Hashable, Sendable, CaseIterable {
    case both
    case horizontalOnly
    case verticalOnly

    /// The single permitted `SplitAxis` when restricted, or `nil` when both axes are allowed.
    public var restrictedAxis: SplitAxis? {
        switch self {
        case .both: nil
        case .horizontalOnly: .horizontal
        case .verticalOnly: .vertical
        }
    }

    /// All split axes permitted by this constraint.
    public var allowedAxes: [SplitAxis] {
        switch self {
        case .both: [.horizontal, .vertical]
        case .horizontalOnly: [.horizontal]
        case .verticalOnly: [.vertical]
        }
    }

    /// All split directions permitted by this constraint.
    public var allowedDirections: [SplitDirection] {
        switch self {
        case .both: SplitDirection.allCases
        case .horizontalOnly: [.leading, .trailing]
        case .verticalOnly: [.top, .bottom]
        }
    }

    /// Preferred default split direction for this constraint.
    public var defaultSplitDirection: SplitDirection {
        switch self {
        case .verticalOnly: .bottom
        case .both, .horizontalOnly: .trailing
        }
    }

    /// Returns whether splitting along `axis` is permitted.
    public func allows(_ axis: SplitAxis) -> Bool {
        switch self {
        case .both: true
        case .horizontalOnly: axis == .horizontal
        case .verticalOnly: axis == .vertical
        }
    }

    /// Returns whether splitting in `direction` is permitted.
    public func allows(_ direction: SplitDirection) -> Bool {
        allows(direction.axis)
    }

    /// Returns whether dropping onto `target` is permitted (center `.swap` is always allowed).
    public func allows<PaneID: Hashable & Sendable>(_ target: AraDropTarget<PaneID>) -> Bool {
        switch target {
        case .swap:
            true
        case .split(_, let direction), .workspaceEdge(let direction):
            allows(direction)
        }
    }
}
