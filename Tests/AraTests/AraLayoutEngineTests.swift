import CoreGraphics
import Foundation
import Testing
@testable import Ara

private struct LayoutPane: Identifiable, Hashable, Codable, Sendable {
    let id: String
    init(_ id: String) { self.id = id }
}

@Suite("AraLayoutEngine")
struct AraLayoutEngineTests {
    @Test("Two-pane horizontal split computes exact non-overlapping frames and divider")
    func twoPaneHorizontalFrames() {
        let splitID = SplitID()
        let tree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"), ratio: 0.5, splitID: splitID)

        let config = AraConfiguration(dividerThickness: 4, minimumPaneSize: CGSize(width: 100, height: 80))
        let result = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 1004, height: 600), configuration: config)

        #expect(result.canvasSize == CGSize(width: 1004, height: 600))
        #expect(result.leafFrames["A"] == CGRect(x: 0, y: 0, width: 500, height: 600))
        #expect(result.dividerLayouts[splitID]?.frame == CGRect(x: 500, y: 0, width: 4, height: 600))
        #expect(result.leafFrames["B"] == CGRect(x: 504, y: 0, width: 500, height: 600))
    }

    @Test("Nested minimum size propagates accurately through mixed H/V splits")
    func nestedMinimumSize() {
        let tree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"))
            .split(paneID: "B", direction: .bottom, newPane: LayoutPane("C"))

        let config = AraConfiguration(dividerThickness: 4, minimumPaneSize: CGSize(width: 120, height: 90))
        let minSize = AraLayoutEngine.minimumSize(of: tree.root!, configuration: config)

        // Width: A (120) + divider (4) + max(B, C) (120) = 244
        // Height: max(A (90), B (90) + divider (4) + C (90)) = 184
        #expect(minSize == CGSize(width: 244, height: 184))
    }

    @Test("Compact iPhone proportional shrink produces valid non-overlapping frames for 4 vertical columns")
    func compactIphoneProportionalShrink() {
        let tree = SplitTree(pane: LayoutPane("1"))
            .split(paneID: "1", direction: .trailing, newPane: LayoutPane("2"))
            .split(paneID: "2", direction: .trailing, newPane: LayoutPane("3"))
            .split(paneID: "3", direction: .trailing, newPane: LayoutPane("4"))
            .equalize()

        let config = AraConfiguration(
            dividerThickness: 4,
            minimumPaneSize: CGSize(width: 140, height: 100),
            absoluteMinimumSpan: 44,
            compactOverflowPolicy: .proportionalShrink
        )

        let iphoneViewport = CGSize(width: 375, height: 667)
        let result = AraLayoutEngine.layout(tree: tree, in: iphoneViewport, configuration: config)

        #expect(result.canvasSize == iphoneViewport)
        #expect(result.leafFrames.count == 4)

        var totalLeafWidth: CGFloat = 0
        for (_, frame) in result.leafFrames {
            #expect(frame.width.isFinite && frame.width > 0)
            #expect(frame.height == 667)
            totalLeafWidth += frame.width
        }
        let totalDividerWidth = result.orderedDividers.reduce(CGFloat(0)) { $0 + $1.frame.width }
        #expect(abs((totalLeafWidth + totalDividerWidth) - iphoneViewport.width) < 0.01)
    }

    @Test("Scrollable canvas policy expands canvas to required minimum size")
    func scrollableCanvasExpansion() {
        let tree = SplitTree(pane: LayoutPane("1"))
            .split(paneID: "1", direction: .trailing, newPane: LayoutPane("2"))
            .split(paneID: "2", direction: .trailing, newPane: LayoutPane("3"))

        let config = AraConfiguration(
            dividerThickness: 4,
            minimumPaneSize: CGSize(width: 180, height: 100),
            compactOverflowPolicy: .scrollableCanvas
        )

        let result = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 375, height: 667), configuration: config)
        // Required width: 180*3 + 4*2 = 548
        #expect(result.requiredMinimumSize.width == 548)
        #expect(result.canvasSize.width == 548)
        #expect(result.canvasSize.height == 667)
    }

    @Test("Drag ratio resolution applies magnetic snap points and detects bounds")
    func dragRatioSnapping() {
        let config = AraConfiguration(snapRatios: [0.25, 0.5, 0.75], snapThreshold: 0.03)

        let snapped = AraLayoutEngine.resolveDragRatio(
            rawRatio: 0.515,
            minRatio: 0.15,
            maxRatio: 0.85,
            configuration: config
        )
        #expect(snapped.ratio == 0.5)
        #expect(snapped.snappedTo == 0.5)
        #expect(!snapped.hitBoundary)

        let free = AraLayoutEngine.resolveDragRatio(
            rawRatio: 0.60,
            minRatio: 0.15,
            maxRatio: 0.85,
            configuration: config
        )
        #expect(abs(free.ratio - 0.60) < 0.0001)
        #expect(free.snappedTo == nil)
        #expect(!free.hitBoundary)

        let bounded = AraLayoutEngine.resolveDragRatio(
            rawRatio: 0.05,
            minRatio: 0.20,
            maxRatio: 0.80,
            configuration: config
        )
        #expect(bounded.ratio == 0.20)
        #expect(bounded.hitBoundary)
    }

    @Test("Zoomed layout fills viewport with zoomed pane and suppresses dividers")
    func zoomedLayout() {
        let tree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"))

        let viewport = CGSize(width: 800, height: 600)
        let result = AraLayoutEngine.layout(tree: tree, in: viewport, zoomedPaneID: "B")

        #expect(result.leafFrames.count == 1)
        #expect(result.leafFrames["B"] == CGRect(origin: .zero, size: viewport))
        #expect(result.orderedDividers.isEmpty)
    }

    @Test("Drop target hit-testing resolves all 5 zones, outer workspace edge, and self-pane ignore")
    func dropTargetHitTesting() {
        let tree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"), ratio: 0.5)

        let config = AraConfiguration(
            dividerThickness: 4,
            dropEdgeZoneFraction: 0.28,
            workspaceEdgeDockInset: 20
        )
        // A = [0..498], divider = [498..502], B = [502..1000]
        let layout = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 1000, height: 600), configuration: config)

        // Hovering over self (A) returns nil
        #expect(AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 200, y: 300), in: layout, configuration: config) == nil)
        #expect(AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 10, y: 10), in: layout, configuration: config) == nil)

        // Center of B -> swap
        let centerB = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 750, y: 300), in: layout, configuration: config)
        #expect(centerB?.target == .swap(targetPaneID: "B"))
        #expect(centerB?.previewRect == layout.leafFrames["B"])

        // Leading edge of B -> split leading
        let leadingB = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 540, y: 300), in: layout, configuration: config)
        #expect(leadingB?.target == .split(targetPaneID: "B", direction: .leading))
        #expect(abs((leadingB?.previewRect.width ?? 0) - (layout.leafFrames["B"]!.width * 0.5)) < 0.01)

        // Top edge of B (outside workspace outer edge inset) -> split top
        let topB = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 750, y: 50), in: layout, configuration: config)
        #expect(topB?.target == .split(targetPaneID: "B", direction: .top))

        // Bottom edge of B (outside workspace outer edge inset) -> split bottom
        let bottomB = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 750, y: 550), in: layout, configuration: config)
        #expect(bottomB?.target == .split(targetPaneID: "B", direction: .bottom))

        // Trailing edge of B (outside workspace outer edge inset) -> split trailing
        let trailingB = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 960, y: 300), in: layout, configuration: config)
        #expect(trailingB?.target == .split(targetPaneID: "B", direction: .trailing))

        // Far right outer edge within workspaceEdgeDockInset (20pt) -> workspaceEdge(.trailing)
        let outerRight = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 992, y: 300), in: layout, configuration: config)
        #expect(outerRight?.target == .workspaceEdge(direction: .trailing))
        #expect(outerRight?.previewRect.height == 600)

        // Far bottom outer edge under B -> workspaceEdge(.bottom)
        let outerBottom = AraLayoutEngine.resolveDropTarget(draggedPaneID: "A", at: CGPoint(x: 750, y: 590), in: layout, configuration: config)
        #expect(outerBottom?.target == .workspaceEdge(direction: .bottom))
        #expect(outerBottom?.previewRect.width == 1000)
    }

    @Test("Spatial navigation resolves adjacent panes in 2x2 grid")
    func spatialNavigationGrid() {
        let tree = SplitTree(pane: LayoutPane("TL"))
            .split(paneID: "TL", direction: .trailing, newPane: LayoutPane("TR"))
            .split(paneID: "TL", direction: .bottom, newPane: LayoutPane("BL"))
            .split(paneID: "TR", direction: .bottom, newPane: LayoutPane("BR"))

        let layout = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 800, height: 600))

        #expect(AraLayoutEngine.spatialNeighbor(from: "TL", direction: .right, in: layout) == "TR")
        #expect(AraLayoutEngine.spatialNeighbor(from: "TL", direction: .down, in: layout) == "BL")
        #expect(AraLayoutEngine.spatialNeighbor(from: "TL", direction: .left, in: layout) == nil)
        #expect(AraLayoutEngine.spatialNeighbor(from: "BR", direction: .up, in: layout) == "TR")
        #expect(AraLayoutEngine.spatialNeighbor(from: "BR", direction: .left, in: layout) == "BL")
    }
}
