import CoreGraphics
import Foundation
import Observation

/// Main observable state controller for an Ara split-pane workspace.
///
/// Manages the immutable `SplitTree`, focus, zoom/maximize, undo/redo history
/// (with drag-resize coalescing), interactive divider and pane drag-and-drop sessions,
/// and snapshot persistence.
@MainActor
@Observable
public final class AraWorkspaceController<Pane: Identifiable & Hashable & Sendable> where Pane.ID: Sendable {
    /// Current split tree representing all panes and dividers.
    public private(set) var tree: SplitTree<Pane>
    /// Currently focused pane identifier, if any.
    public private(set) var focusedPaneID: Pane.ID?
    /// Currently zoomed (maximized) pane identifier, if any.
    public private(set) var zoomedPaneID: Pane.ID?
    /// Active divider currently being dragged by the user.
    public private(set) var activeDragSplitID: SplitID?
    /// Active touch drag-and-drop session when the user is dragging a pane to re-dock or swap.
    public private(set) var activePaneDrag: AraPaneDragSession<Pane.ID>?
    /// Active split axis constraint (e.g. vertical-only on iPhone portrait, horizontal-only on iPhone landscape).
    public private(set) var allowedSplitAxes: AraAllowedSplitAxes

    private var history: UndoHistory<WorkspaceSnapshot<Pane>>
    private var preDragSnapshot: WorkspaceSnapshot<Pane>?

    /// Creates a workspace initialized with a single pane.
    public init(
        initialPane: Pane,
        undoLimit: Int = 50,
        allowedSplitAxes: AraAllowedSplitAxes = .both
    ) {
        self.tree = SplitTree(pane: initialPane)
        self.focusedPaneID = initialPane.id
        self.zoomedPaneID = nil
        self.allowedSplitAxes = allowedSplitAxes
        self.history = UndoHistory(limit: undoLimit)
    }

    /// Creates a workspace from an existing snapshot.
    public init(
        snapshot: WorkspaceSnapshot<Pane>,
        undoLimit: Int = 50,
        allowedSplitAxes: AraAllowedSplitAxes = .both
    ) {
        let effectiveTree = allowedSplitAxes.restrictedAxis.map { snapshot.tree.reoriented(to: $0) } ?? snapshot.tree
        self.tree = effectiveTree
        self.allowedSplitAxes = allowedSplitAxes
        self.history = UndoHistory(limit: undoLimit)
        let normalized = Self.normalizedState(
            tree: effectiveTree,
            focusedPaneID: snapshot.focusedPaneID,
            zoomedPaneID: snapshot.zoomedPaneID
        )
        self.focusedPaneID = normalized.focusedPaneID
        self.zoomedPaneID = normalized.zoomedPaneID
    }

    /// Creates an empty workspace.
    public init(
        undoLimit: Int = 50,
        allowedSplitAxes: AraAllowedSplitAxes = .both
    ) {
        self.tree = SplitTree()
        self.focusedPaneID = nil
        self.zoomedPaneID = nil
        self.allowedSplitAxes = allowedSplitAxes
        self.history = UndoHistory(limit: undoLimit)
    }

    /// Updates the active split axis constraint and reorients existing splits if needed without recording undo.
    public func setAllowedSplitAxes(_ newAxes: AraAllowedSplitAxes) {
        if newAxes != allowedSplitAxes {
            cancelTransientGestures()
            allowedSplitAxes = newAxes
        }
        if let axis = newAxes.restrictedAxis {
            let reoriented = tree.reoriented(to: axis)
            if reoriented != tree {
                cancelTransientGestures()
                tree = reoriented
            }
        }
    }

    // MARK: - Derived State

    /// All leaf panes in deterministic depth-first order.
    public var orderedLeaves: [Pane] {
        tree.leaves
    }

    /// Number of leaf panes in the workspace.
    public var paneCount: Int {
        tree.leafCount
    }

    /// Whether a pane is currently zoomed/maximized.
    public var isZoomed: Bool {
        zoomedPaneID != nil
    }

    /// Whether an undo operation is available.
    public var canUndo: Bool {
        history.canUndo
    }

    /// Whether a redo operation is available.
    public var canRedo: Bool {
        history.canRedo
    }

    /// Serializable snapshot representing the current workspace state.
    public var snapshot: WorkspaceSnapshot<Pane> {
        get {
            WorkspaceSnapshot(
                tree: tree,
                focusedPaneID: focusedPaneID,
                zoomedPaneID: zoomedPaneID
            )
        }
        set {
            cancelTransientGestures()
            applySnapshot(newValue, recordUndo: true)
        }
    }

    // MARK: - Split, Close, Swap, Move, Equalize

    /// Splits the specified pane along `direction` with `newPane`, focusing the newly inserted pane.
    @discardableResult
    public func split(
        paneID: Pane.ID,
        direction: SplitDirection,
        with newPane: Pane,
        ratio: CGFloat = 0.5
    ) -> Bool {
        guard allowedSplitAxes.allows(direction) else { return false }
        let updated = tree.split(paneID: paneID, direction: direction, newPane: newPane, ratio: ratio)
        guard updated != tree else { return false }

        cancelTransientGestures()
        recordCurrentSnapshot()
        tree = updated
        focusedPaneID = newPane.id
        // Un-zoom when splitting so the user immediately sees the newly created pane.
        zoomedPaneID = nil
        return true
    }

    /// Splits the currently focused pane (or the first pane if none is focused).
    /// If the workspace is empty, inserts `newPane` as the root pane.
    @discardableResult
    public func splitFocused(
        _ direction: SplitDirection,
        with newPane: Pane,
        ratio: CGFloat = 0.5
    ) -> Bool {
        if tree.isEmpty {
            cancelTransientGestures()
            recordCurrentSnapshot()
            tree = SplitTree(pane: newPane)
            focusedPaneID = newPane.id
            zoomedPaneID = nil
            return true
        }

        guard let targetID = focusedPaneID ?? tree.leaves.first?.id else {
            return false
        }
        return split(paneID: targetID, direction: direction, with: newPane, ratio: ratio)
    }

    /// Closes `paneID`, promoting its sibling and moving focus intelligently.
    ///
    /// - Parameters:
    ///   - paneID: Pane to remove.
    ///   - layoutHint: Optional current `LayoutResult` used to transfer focus to the nearest spatial neighbor.
    @discardableResult
    public func close(
        paneID: Pane.ID,
        layoutHint: LayoutResult<Pane.ID>? = nil
    ) -> Bool {
        guard tree.contains(paneID: paneID) else { return false }

        let oldLeaves = tree.leaves
        let oldIndex = oldLeaves.firstIndex(where: { $0.id == paneID })

        let spatialFallback: Pane.ID? = {
            guard let layoutHint else { return nil }
            for direction in [FocusDirection.left, .up, .right, .down] {
                if let neighbor = AraLayoutEngine.spatialNeighbor(from: paneID, direction: direction, in: layoutHint) {
                    return neighbor
                }
            }
            return nil
        }()

        let updated = tree.close(paneID: paneID)
        guard updated != tree else { return false }

        cancelTransientGestures()
        recordCurrentSnapshot()
        tree = updated

        if zoomedPaneID == paneID || updated.leafCount <= 1 {
            zoomedPaneID = nil
        }

        if focusedPaneID == paneID {
            if let spatialFallback, updated.contains(paneID: spatialFallback) {
                focusedPaneID = spatialFallback
            } else if let oldIndex {
                let remaining = updated.leaves
                if remaining.isEmpty {
                    focusedPaneID = nil
                } else {
                    let clampedIndex = min(oldIndex, remaining.count - 1)
                    focusedPaneID = remaining[clampedIndex].id
                }
            } else {
                focusedPaneID = updated.leaves.first?.id
            }
        }
        return true
    }

    /// Closes the currently focused pane.
    @discardableResult
    public func closeFocused(layoutHint: LayoutResult<Pane.ID>? = nil) -> Bool {
        guard let targetID = focusedPaneID else { return false }
        return close(paneID: targetID, layoutHint: layoutHint)
    }

    /// Equalizes all split ratios recursively so sibling subtrees receive proportional space.
    public func equalize() {
        let updated = tree.equalize()
        guard updated != tree else { return }
        cancelTransientGestures()
        recordCurrentSnapshot()
        tree = updated
    }

    /// Swaps two panes in place while preserving tree topology and split ratios.
    @discardableResult
    public func swap(_ firstPaneID: Pane.ID, _ secondPaneID: Pane.ID) -> Bool {
        let updated = tree.swap(firstPaneID, secondPaneID)
        guard updated != tree else { return false }
        cancelTransientGestures()
        recordCurrentSnapshot()
        tree = updated
        return true
    }

    /// Moves `paneID` to `target` (swap, edge split, or workspace edge dock) and focuses it.
    @discardableResult
    public func move(
        paneID: Pane.ID,
        to target: AraDropTarget<Pane.ID>,
        ratio: CGFloat = 0.5
    ) -> Bool {
        guard allowedSplitAxes.allows(target) else { return false }
        let updated = tree.move(paneID: paneID, to: target, ratio: ratio)
        guard updated != tree else { return false }
        cancelTransientGestures()
        recordCurrentSnapshot()
        tree = updated
        focusedPaneID = paneID
        zoomedPaneID = nil
        return true
    }

    /// Updates a leaf pane's data in place without recording an undo entry.
    public func updatePane(_ pane: Pane) {
        let updated = tree.updatePane(pane)
        if updated != tree {
            tree = updated
        }
    }

    // MARK: - Focus & Zoom

    /// Focuses `paneID` if it exists in the workspace.
    public func focus(_ paneID: Pane.ID) {
        guard tree.contains(paneID: paneID) else { return }
        if zoomedPaneID != nil && zoomedPaneID != paneID {
            cancelTransientGestures()
            zoomedPaneID = nil
        }
        focusedPaneID = paneID
    }

    /// Moves focus spatially in `direction` using `AraLayoutEngine`.
    @discardableResult
    public func focus(
        direction: FocusDirection,
        in viewportSize: CGSize,
        configuration: AraConfiguration = .default
    ) -> Bool {
        guard !isZoomed, let currentID = focusedPaneID else { return false }
        let layout = AraLayoutEngine.layout(
            tree: tree,
            in: viewportSize,
            configuration: configuration,
            zoomedPaneID: nil
        )
        guard let neighbor = AraLayoutEngine.spatialNeighbor(from: currentID, direction: direction, in: layout) else {
            return false
        }
        focusedPaneID = neighbor
        return true
    }

    /// Toggles zoom (maximize) for `paneID` (or the focused pane if omitted).
    public func toggleZoom(paneID: Pane.ID? = nil) {
        let target = paneID ?? focusedPaneID
        guard let target, tree.contains(paneID: target) else { return }
        if zoomedPaneID == target {
            cancelTransientGestures()
            zoomedPaneID = nil
        } else {
            guard tree.leafCount > 1 else { return }
            cancelTransientGestures()
            focusedPaneID = target
            zoomedPaneID = target
        }
    }

    /// Exits zoom mode if active.
    public func unzoom() {
        guard zoomedPaneID != nil else { return }
        cancelTransientGestures()
        zoomedPaneID = nil
    }

    // MARK: - Interactive Divider Resizing (Undo-Coalesced)

    /// Begins an interactive drag on `splitID`, capturing a single pre-drag snapshot for undo coalescing.
    public func beginInteractiveResize(splitID: SplitID) {
        guard tree.ratio(for: splitID) != nil else { return }
        if let activeDragSplitID, activeDragSplitID != splitID {
            return
        }
        activePaneDrag = nil
        if activeDragSplitID == nil {
            preDragSnapshot = snapshot
        }
        activeDragSplitID = splitID
    }

    /// Updates the ratio of `splitID` during an interactive drag without pushing intermediate undo steps.
    public func updateInteractiveResize(splitID: SplitID, ratio: CGFloat) {
        guard activeDragSplitID == nil || activeDragSplitID == splitID else { return }
        let updated = tree.setRatio(ratio, for: splitID)
        if updated != tree {
            tree = updated
        }
    }

    /// Finalizes an interactive divider drag, recording exactly one undo step if the tree changed.
    public func endInteractiveResize(splitID: SplitID) {
        guard activeDragSplitID == splitID else { return }
        if let startSnapshot = preDragSnapshot, startSnapshot.tree != tree {
            history.record(startSnapshot)
        }
        preDragSnapshot = nil
        activeDragSplitID = nil
    }

    /// Programmatically resets a split divider to `ratio` (e.g. on double-tap) as a single undoable step.
    public func resetSplitRatio(splitID: SplitID, to ratio: CGFloat = 0.5) {
        let updated = tree.setRatio(ratio, for: splitID)
        guard updated != tree else { return }
        cancelTransientGestures()
        recordCurrentSnapshot()
        tree = updated
    }

    // MARK: - Interactive Pane Drag-and-Drop

    /// Begins a touch drag-and-drop session for `paneID`.
    /// No-op when fewer than 2 panes exist or while zoomed.
    @discardableResult
    public func beginPaneDrag(paneID: Pane.ID, at location: CGPoint) -> Bool {
        guard activePaneDrag == nil, !isZoomed, tree.leafCount >= 2, tree.contains(paneID: paneID) else {
            return false
        }
        activeDragSplitID = nil
        preDragSnapshot = nil
        focusedPaneID = paneID
        activePaneDrag = AraPaneDragSession(
            draggedPaneID: paneID,
            currentLocation: location,
            hoveredTarget: nil,
            previewRect: nil
        )
        return true
    }

    /// Updates the active pane drag location and resolves the hovered drop target.
    ///
    /// - Returns: `true` if `hoveredTarget` changed (useful for firing a subtle selection haptic).
    @discardableResult
    public func updatePaneDrag(
        location: CGPoint,
        in layout: LayoutResult<Pane.ID>,
        configuration: AraConfiguration = .default
    ) -> Bool {
        guard var session = activePaneDrag else { return false }
        let previousTarget = session.hoveredTarget
        session.currentLocation = location

        if let resolved = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: session.draggedPaneID,
            at: location,
            in: layout,
            configuration: configuration,
            allowedSplitAxes: allowedSplitAxes
        ) {
            session.hoveredTarget = resolved.target
            session.previewRect = resolved.previewRect
        } else {
            session.hoveredTarget = nil
            session.previewRect = nil
        }

        activePaneDrag = session
        return session.hoveredTarget != previousTarget
    }

    /// Commits the active pane drag if a valid drop target is hovered, then clears the drag session.
    @discardableResult
    public func endPaneDrag() -> Bool {
        guard let session = activePaneDrag else { return false }
        activePaneDrag = nil

        guard let target = session.hoveredTarget else {
            return false
        }
        let ratio: CGFloat = switch target {
        case .workspaceEdge: AraLayoutEngine.workspaceEdgeDockRatio
        case .split, .swap: 0.5
        }
        return move(paneID: session.draggedPaneID, to: target, ratio: ratio)
    }

    /// Cancels the active pane drag without mutating the tree or undo history.
    public func cancelPaneDrag() {
        activePaneDrag = nil
    }

    // MARK: - Undo / Redo

    /// Restores the previous workspace snapshot from the undo stack.
    @discardableResult
    public func undo() -> Bool {
        cancelTransientGestures()
        guard let previous = history.undo(from: snapshot) else { return false }
        applySnapshot(previous, recordUndo: false)
        return true
    }

    /// Re-applies the next workspace snapshot from the redo stack.
    @discardableResult
    public func redo() -> Bool {
        cancelTransientGestures()
        guard let next = history.redo(from: snapshot) else { return false }
        applySnapshot(next, recordUndo: false)
        return true
    }

    /// Replaces the entire workspace state, optionally clearing undo history.
    public func reset(to newSnapshot: WorkspaceSnapshot<Pane>, clearHistory: Bool = false) {
        cancelTransientGestures()
        if clearHistory {
            history.clear()
            applySnapshot(newSnapshot, recordUndo: false)
        } else {
            applySnapshot(newSnapshot, recordUndo: true)
        }
    }

    // MARK: - Helpers

    private func recordCurrentSnapshot() {
        history.record(snapshot)
    }

    private func applySnapshot(_ newSnapshot: WorkspaceSnapshot<Pane>, recordUndo: Bool) {
        let effectiveTree = allowedSplitAxes.restrictedAxis.map { newSnapshot.tree.reoriented(to: $0) } ?? newSnapshot.tree
        let normalized = Self.normalizedState(
            tree: effectiveTree,
            focusedPaneID: newSnapshot.focusedPaneID,
            zoomedPaneID: newSnapshot.zoomedPaneID
        )
        let targetSnapshot = WorkspaceSnapshot(
            tree: effectiveTree,
            focusedPaneID: normalized.focusedPaneID,
            zoomedPaneID: normalized.zoomedPaneID
        )
        if recordUndo, targetSnapshot != snapshot {
            recordCurrentSnapshot()
        }
        tree = targetSnapshot.tree
        focusedPaneID = targetSnapshot.focusedPaneID
        zoomedPaneID = targetSnapshot.zoomedPaneID
    }

    private func cancelTransientGestures() {
        activeDragSplitID = nil
        preDragSnapshot = nil
        activePaneDrag = nil
    }

    private static func normalizedState(
        tree: SplitTree<Pane>,
        focusedPaneID: Pane.ID?,
        zoomedPaneID: Pane.ID?
    ) -> (focusedPaneID: Pane.ID?, zoomedPaneID: Pane.ID?) {
        guard !tree.isEmpty else { return (nil, nil) }
        let validZoom = tree.leafCount > 1 ? validatedPaneID(zoomedPaneID, in: tree) : nil
        let validFocus = validZoom ?? validatedPaneID(focusedPaneID, in: tree) ?? tree.leaves.first?.id
        return (validFocus, validZoom)
    }

    private static func validatedPaneID(_ paneID: Pane.ID?, in tree: SplitTree<Pane>) -> Pane.ID? {
        guard let paneID, tree.contains(paneID: paneID) else { return nil }
        return paneID
    }
}

// MARK: - Persistence Helpers

extension AraWorkspaceController where Pane: Codable, Pane.ID: Codable {
    /// Encodes the current `WorkspaceSnapshot` to JSON data.
    public func encodeSnapshot(encoder: JSONEncoder = JSONEncoder()) throws -> Data {
        try encoder.encode(snapshot)
    }

    /// Decodes a JSON `WorkspaceSnapshot` and applies it to the workspace.
    public func restoreSnapshot(
        from data: Data,
        decoder: JSONDecoder = JSONDecoder(),
        clearHistory: Bool = false
    ) throws {
        let decoded = try decoder.decode(WorkspaceSnapshot<Pane>.self, from: data)
        reset(to: decoded, clearHistory: clearHistory)
    }
}
