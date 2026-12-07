import CoreGraphics
import Foundation

/// Describes where a dragged pane will land when dropped.
public enum AraDropTarget<PaneID: Hashable & Sendable>: Equatable, Hashable, Sendable {
    /// Swap the dragged pane in place with `targetPaneID`.
    case swap(targetPaneID: PaneID)
    /// Remove the dragged pane from its old location and split `targetPaneID` along `direction`.
    case split(targetPaneID: PaneID, direction: SplitDirection)
    /// Remove the dragged pane from its old location and dock it along the outer edge of the entire workspace.
    case workspaceEdge(direction: SplitDirection)
}

/// Live transient state for an active touch drag-and-drop gesture on a pane.
public struct AraPaneDragSession<PaneID: Hashable & Sendable>: Equatable, Sendable {
    /// Identifier of the pane being dragged.
    public let draggedPaneID: PaneID
    /// Current touch location in the workspace coordinate space.
    public var currentLocation: CGPoint
    /// Currently hovered drop target, if any.
    public var hoveredTarget: AraDropTarget<PaneID>?
    /// Preview frame in workspace coordinates for `hoveredTarget`, if any.
    public var previewRect: CGRect?

    public init(
        draggedPaneID: PaneID,
        currentLocation: CGPoint,
        hoveredTarget: AraDropTarget<PaneID>? = nil,
        previewRect: CGRect? = nil
    ) {
        self.draggedPaneID = draggedPaneID
        self.currentLocation = currentLocation
        self.hoveredTarget = hoveredTarget
        self.previewRect = previewRect
    }
}
