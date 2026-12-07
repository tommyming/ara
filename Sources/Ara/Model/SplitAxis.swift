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
