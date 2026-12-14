import CoreGraphics
import Foundation
import Testing
@testable import Ara

private struct ControllerPane: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String

    init(_ id: String, name: String? = nil) {
        self.id = id
        self.name = name ?? id
    }
}

@Suite("AraWorkspaceController")
@MainActor
struct AraWorkspaceControllerTests {
    @Test("Focus moves to new pane on split and transfers cleanly on close")
    func focusAndCloseLifecycle() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        #expect(controller.focusedPaneID == "A")

        controller.splitFocused(.trailing, with: ControllerPane("B"))
        #expect(controller.focusedPaneID == "B")
        #expect(controller.paneCount == 2)

        controller.splitFocused(.bottom, with: ControllerPane("C"))
        #expect(controller.focusedPaneID == "C")
        #expect(controller.paneCount == 3)

        let layout = AraLayoutEngine.layout(tree: controller.tree, in: CGSize(width: 800, height: 600))
        controller.close(paneID: "C", layoutHint: layout)
        #expect(controller.paneCount == 2)
        #expect(controller.focusedPaneID == "A" || controller.focusedPaneID == "B")
    }

    @Test("Zoom toggles cleanly and clears when zoomed pane closes or splits")
    func zoomLifecycle() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        controller.splitFocused(.trailing, with: ControllerPane("B"))

        controller.toggleZoom(paneID: "A")
        #expect(controller.isZoomed)
        #expect(controller.zoomedPaneID == "A")
        #expect(controller.focusedPaneID == "A")

        // Closing zoomed pane clears zoom
        controller.close(paneID: "A")
        #expect(!controller.isZoomed)
        #expect(controller.zoomedPaneID == nil)
        #expect(controller.focusedPaneID == "B")

        // Splitting clears zoom
        controller.splitFocused(.trailing, with: ControllerPane("C"))
        controller.toggleZoom(paneID: "B")
        #expect(controller.isZoomed)
        controller.splitFocused(.bottom, with: ControllerPane("D"))
        #expect(!controller.isZoomed)
    }

    @Test("Interactive divider resize coalesces many updates into a single undo entry")
    func interactiveDragUndoCoalescing() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        controller.splitFocused(.trailing, with: ControllerPane("B"))
        let splitID = controller.tree.splitIDs.first!

        // Undo stack currently has 1 entry (the split)
        controller.beginInteractiveResize(splitID: splitID)
        for step in 1...100 {
            let ratio = 0.5 + (CGFloat(step) * 0.002)
            controller.updateInteractiveResize(splitID: splitID, ratio: ratio)
        }
        controller.endInteractiveResize(splitID: splitID)

        #expect(abs((controller.tree.ratio(for: splitID) ?? 0) - 0.7) < 0.001)

        // Single undo reverts entire 100-tick drag back to 0.5
        #expect(controller.undo())
        #expect(abs((controller.tree.ratio(for: splitID) ?? 0) - 0.5) < 0.001)

        // Redo reapplies 0.7
        #expect(controller.redo())
        #expect(abs((controller.tree.ratio(for: splitID) ?? 0) - 0.7) < 0.001)

        // Zero-delta drag adds NO undo entry
        controller.beginInteractiveResize(splitID: splitID)
        controller.endInteractiveResize(splitID: splitID)
        #expect(controller.undo())
        #expect(abs((controller.tree.ratio(for: splitID) ?? 0) - 0.5) < 0.001)
    }

    @Test("Pane drag-and-drop session commits 1 undo step on valid drop and 0 on cancel or self-drop")
    func paneDragAndDropLifecycle() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))

        // Single pane cannot start drag
        #expect(!controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 50, y: 50)))

        controller.splitFocused(.trailing, with: ControllerPane("B"))

        // Zoomed workspace cannot start drag
        controller.toggleZoom(paneID: "A")
        #expect(!controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 50, y: 50)))
        controller.unzoom()

        let layout = AraLayoutEngine.layout(tree: controller.tree, in: CGSize(width: 1000, height: 600))

        // Start dragging A and hover over center of B (swap)
        #expect(controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 200, y: 300)))
        let changed1 = controller.updatePaneDrag(location: CGPoint(x: 750, y: 300), in: layout)
        #expect(changed1)
        #expect(controller.activePaneDrag?.hoveredTarget == .swap(targetPaneID: "B"))

        // Hovering same target returns false (no redundant haptic)
        let changed2 = controller.updatePaneDrag(location: CGPoint(x: 760, y: 305), in: layout)
        #expect(!changed2)

        // Commit drop
        #expect(controller.endPaneDrag())
        #expect(controller.activePaneDrag == nil)
        #expect(controller.orderedLeaves.map(\.id) == ["B", "A"])
        #expect(controller.focusedPaneID == "A")

        // Single undo restores ["A", "B"]
        #expect(controller.undo())
        #expect(controller.orderedLeaves.map(\.id) == ["A", "B"])

        // Cancel drag leaves tree untouched
        #expect(controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 200, y: 300)))
        controller.updatePaneDrag(location: CGPoint(x: 750, y: 550), in: layout)
        controller.cancelPaneDrag()
        #expect(controller.activePaneDrag == nil)
        #expect(controller.orderedLeaves.map(\.id) == ["A", "B"])
    }

    @Test("Snapshot JSON encode and restore reproduces tree, focus, and zoom state")
    func snapshotPersistence() throws {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A", name: "Main"))
        controller.splitFocused(.trailing, with: ControllerPane("B", name: "Logs"))
        controller.splitFocused(.bottom, with: ControllerPane("C", name: "Notes"))
        controller.toggleZoom(paneID: "B")

        let data = try controller.encodeSnapshot()

        let restored = AraWorkspaceController<ControllerPane>()
        try restored.restoreSnapshot(from: data, clearHistory: true)

        #expect(restored.tree == controller.tree)
        #expect(restored.focusedPaneID == "B")
        #expect(restored.zoomedPaneID == "B")
        #expect(!restored.canUndo)
    }

    @Test("Workspace-edge drop commits matching preview ratio")
    func workspaceEdgeDropCommitsMatchingPreviewRatio() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        controller.splitFocused(.trailing, with: ControllerPane("B"))
        controller.splitFocused(.bottom, with: ControllerPane("C"))

        let viewport = CGSize(width: 1000, height: 600)
        let layout = AraLayoutEngine.layout(tree: controller.tree, in: viewport)

        #expect(controller.beginPaneDrag(paneID: "B", at: CGPoint(x: 750, y: 150)))
        #expect(controller.updatePaneDrag(location: CGPoint(x: 200, y: 5), in: layout))
        let previewHeight = controller.activePaneDrag?.previewRect?.height ?? 0
        let previewFraction = previewHeight / viewport.height

        #expect(controller.endPaneDrag())
        let afterLayout = AraLayoutEngine.layout(tree: controller.tree, in: viewport)
        let committedHeight = afterLayout.leafFrames["B"]?.height ?? 0
        let committedFraction = committedHeight / viewport.height
        #expect(abs(committedFraction - previewFraction) < 0.01)
    }

    @Test("Workspace mutations cancel transient drag state and guard concurrent divider drags")
    func mutationsCancelTransientDragState() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        controller.splitFocused(.trailing, with: ControllerPane("B"))

        // toggleZoom cancels activePaneDrag
        #expect(controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 100, y: 100)))
        controller.toggleZoom(paneID: "A")
        #expect(controller.activePaneDrag == nil)
        controller.unzoom()

        // split cancels both activePaneDrag and activeDragSplitID
        let s1 = controller.tree.splitIDs.first!
        #expect(controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 100, y: 100)))
        controller.splitFocused(.bottom, with: ControllerPane("C"))
        #expect(controller.activePaneDrag == nil)

        // equalize cancels activeDragSplitID
        controller.beginInteractiveResize(splitID: s1)
        controller.updateInteractiveResize(splitID: s1, ratio: 0.7)
        controller.equalize()
        #expect(controller.activeDragSplitID == nil)

        // swap cancels activePaneDrag
        #expect(controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 100, y: 100)))
        #expect(controller.swap("A", "C"))
        #expect(controller.activePaneDrag == nil)

        // close cancels activeDragSplitID
        controller.beginInteractiveResize(splitID: s1)
        #expect(controller.close(paneID: "C"))
        #expect(controller.activeDragSplitID == nil)

        // snapshot setter cancels transient drags
        #expect(controller.beginPaneDrag(paneID: "A", at: CGPoint(x: 100, y: 100)))
        controller.snapshot = WorkspaceSnapshot(tree: controller.tree, focusedPaneID: "B", zoomedPaneID: nil)
        #expect(controller.activePaneDrag == nil)

        // Concurrent divider drag guard
        controller.splitFocused(.bottom, with: ControllerPane("D"))
        let splitIDs = controller.tree.splitIDs
        let firstSplit = splitIDs[0]
        let secondSplit = splitIDs[1]
        controller.beginInteractiveResize(splitID: firstSplit)
        controller.beginInteractiveResize(splitID: secondSplit)
        #expect(controller.activeDragSplitID == firstSplit)

        let beforeSecondRatio = controller.tree.ratio(for: secondSplit)
        controller.updateInteractiveResize(splitID: secondSplit, ratio: 0.2)
        #expect(controller.tree.ratio(for: secondSplit) == beforeSecondRatio)
        controller.endInteractiveResize(splitID: firstSplit)
        #expect(controller.activeDragSplitID == nil)
    }

    @Test("Zoom and focus invariants hold across mutations and snapshots")
    func zoomAndFocusInvariants() {
        // 1-pane workspace cannot zoom
        let single = AraWorkspaceController(initialPane: ControllerPane("A"))
        single.toggleZoom()
        #expect(!single.isZoomed)
        #expect(single.zoomedPaneID == nil)

        // Setting identical normalized snapshot records no-op undo
        single.snapshot = WorkspaceSnapshot(tree: single.tree, focusedPaneID: nil, zoomedPaneID: nil)
        #expect(!single.canUndo)

        // Closing non-zoomed sibling clears zoom when 1 pane remains
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        controller.splitFocused(.trailing, with: ControllerPane("B"))
        controller.toggleZoom(paneID: "A")
        #expect(controller.isZoomed)
        #expect(controller.close(paneID: "B"))
        #expect(controller.paneCount == 1)
        #expect(controller.zoomedPaneID == nil)
        #expect(controller.focusedPaneID == "A")

        // Focusing another pane while zoomed unzooms
        controller.splitFocused(.trailing, with: ControllerPane("B"))
        controller.toggleZoom(paneID: "A")
        controller.focus("A")
        #expect(controller.zoomedPaneID == "A")
        controller.focus("B")
        #expect(controller.zoomedPaneID == nil)
        #expect(controller.focusedPaneID == "B")

        // Snapshot init normalizes mismatched zoom/focus and 1-pane zoom
        let twoTree = SplitTree(pane: ControllerPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: ControllerPane("B"))
        let normalizedTwo = AraWorkspaceController(
            snapshot: WorkspaceSnapshot(tree: twoTree, focusedPaneID: "B", zoomedPaneID: "A")
        )
        #expect(normalizedTwo.zoomedPaneID == "A")
        #expect(normalizedTwo.focusedPaneID == "A")

        let oneTree = SplitTree(pane: ControllerPane("A"))
        let normalizedOne = AraWorkspaceController(
            snapshot: WorkspaceSnapshot(tree: oneTree, focusedPaneID: "A", zoomedPaneID: "A")
        )
        #expect(normalizedOne.zoomedPaneID == nil)
        #expect(normalizedOne.focusedPaneID == "A")
    }

    @Test("UndoHistory clears stale redo stack when deduplicating record")
    func undoHistoryClearsStaleRedoOnDeduplicatedRecord() {
        var history = UndoHistory<Int>(limit: 10)
        history.record(1)
        history.record(2)
        _ = history.undo(from: 3)
        history.record(1)

        #expect(!history.canRedo)
        #expect(history.redoCount == 0)
        #expect(history.undoCount == 1)
    }

    @Test("Keyboard shortcut availability guards last pane close and undo/redo states")
    func keyboardShortcutAvailabilityGuardsLastPaneAndUndo() {
        let controller = AraWorkspaceController(initialPane: ControllerPane("A"))
        let singleDefault = AraKeyboardShortcutAvailability(controller: controller)
        #expect(!singleDefault.canClose)
        #expect(!singleDefault.canToggleZoom)
        #expect(!singleDefault.canEqualize)
        #expect(!singleDefault.canUndo)
        #expect(!singleDefault.canRedo)

        let singleAllowClose = AraKeyboardShortcutAvailability(controller: controller, allowClosingLastPane: true)
        #expect(singleAllowClose.canClose)

        controller.splitFocused(.trailing, with: ControllerPane("B"))
        let twoPanes = AraKeyboardShortcutAvailability(controller: controller)
        #expect(twoPanes.canClose)
        #expect(twoPanes.canToggleZoom)
        #expect(twoPanes.canEqualize)
        #expect(twoPanes.canUndo)
        #expect(!twoPanes.canRedo)

        #expect(controller.undo())
        let afterUndo = AraKeyboardShortcutAvailability(controller: controller)
        #expect(!afterUndo.canUndo)
        #expect(afterUndo.canRedo)
    }

    @Test("Allowed split axes restricts splits and moves and reorients existing tree on rotation")
    func allowedSplitAxesRestrictsSplitsMovesAndReorientsOnRotation() {
        let controller = AraWorkspaceController(
            initialPane: ControllerPane("A"),
            allowedSplitAxes: .verticalOnly
        )

        // Portrait iPhone: horizontal splits rejected, vertical splits succeed
        #expect(!controller.splitFocused(.trailing, with: ControllerPane("B")))
        #expect(!controller.splitFocused(.leading, with: ControllerPane("B")))
        #expect(controller.paneCount == 1)

        #expect(controller.splitFocused(.bottom, with: ControllerPane("B")))
        #expect(controller.paneCount == 2)
        if case .split(_, let axis, _, _, _) = controller.tree.root {
            #expect(axis == .vertical)
        } else {
            Issue.record("Expected vertical split in portrait mode")
        }

        // Disallowed move(.split .trailing) rejected, swap allowed
        #expect(!controller.move(paneID: "A", to: .split(targetPaneID: "B", direction: .trailing)))
        #expect(controller.move(paneID: "A", to: .swap(targetPaneID: "B")))
        #expect(controller.orderedLeaves.map(\.id) == ["B", "A"])

        // Rotate to landscape (horizontalOnly): existing split reorients to horizontal without adding undo entry
        let undoBeforeRotate = controller.canUndo
        controller.setAllowedSplitAxes(.horizontalOnly)
        #expect(controller.allowedSplitAxes == .horizontalOnly)
        #expect(controller.canUndo == undoBeforeRotate)
        if case .split(_, let axis, _, _, _) = controller.tree.root {
            #expect(axis == .horizontal)
        } else {
            Issue.record("Expected horizontal split after rotating to landscape")
        }

        // Landscape iPhone: vertical splits rejected, horizontal splits succeed
        #expect(!controller.splitFocused(.bottom, with: ControllerPane("C")))
        #expect(controller.splitFocused(.trailing, with: ControllerPane("C")))
        #expect(controller.paneCount == 3)

        // Undo while in horizontalOnly keeps existing tree horizontally oriented
        #expect(controller.undo())
        if case .split(_, let axis, _, _, _) = controller.tree.root {
            #expect(axis == .horizontal)
        } else {
            Issue.record("Expected undo to remain reoriented to horizontal")
        }
    }

    @Test("Keyboard shortcut availability respects allowedSplitAxes")
    func keyboardShortcutAvailabilityRespectsAllowedSplitAxes() {
        let controller = AraWorkspaceController(
            initialPane: ControllerPane("A"),
            allowedSplitAxes: .verticalOnly
        )
        let verticalOnly = AraKeyboardShortcutAvailability(controller: controller)
        #expect(!verticalOnly.canSplitHorizontal)
        #expect(verticalOnly.canSplitVertical)

        controller.setAllowedSplitAxes(.horizontalOnly)
        let horizontalOnly = AraKeyboardShortcutAvailability(controller: controller)
        #expect(horizontalOnly.canSplitHorizontal)
        #expect(!horizontalOnly.canSplitVertical)

        controller.setAllowedSplitAxes(.both)
        let both = AraKeyboardShortcutAvailability(controller: controller)
        #expect(both.canSplitHorizontal)
        #expect(both.canSplitVertical)
    }
}
