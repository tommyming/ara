import Foundation

/// Serializable snapshot of a workspace's split tree, active focus, and zoom state.
public struct WorkspaceSnapshot<Pane: Identifiable & Hashable & Sendable>: Equatable, Sendable where Pane.ID: Sendable {
    public var tree: SplitTree<Pane>
    public var focusedPaneID: Pane.ID?
    public var zoomedPaneID: Pane.ID?

    public init(
        tree: SplitTree<Pane>,
        focusedPaneID: Pane.ID? = nil,
        zoomedPaneID: Pane.ID? = nil
    ) {
        self.tree = tree
        self.focusedPaneID = focusedPaneID
        self.zoomedPaneID = zoomedPaneID
    }
}

extension WorkspaceSnapshot: Codable where Pane: Codable, Pane.ID: Codable {}
