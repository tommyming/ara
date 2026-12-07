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
        controller.toggleZoom(paneID: "B")
        #expect(controller.isZoomed)
        controller.splitFocused(.bottom, with: ControllerPane("C"))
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
}
