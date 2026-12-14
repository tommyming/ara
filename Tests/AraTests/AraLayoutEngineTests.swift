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

    @Test("Compact overflow preserves nested absoluteMinimumSpan for every leaf")
    func compactOverflowPreservesNestedAbsoluteMinimumSpan() {
        let rootSplitID = SplitID()
        let tree = SplitTree(pane: LayoutPane("1"))
            .split(paneID: "1", direction: .trailing, newPane: LayoutPane("2"), splitID: rootSplitID)
            .split(paneID: "2", direction: .trailing, newPane: LayoutPane("3"))
            .split(paneID: "3", direction: .trailing, newPane: LayoutPane("4"))

        let config = AraConfiguration(
            dividerThickness: 4,
            minimumPaneSize: CGSize(width: 140, height: 100),
            absoluteMinimumSpan: 44,
            compactOverflowPolicy: .proportionalShrink
        )

        let viewport = CGSize(width: 375, height: 667)
        let layout = AraLayoutEngine.layout(tree: tree, in: viewport, configuration: config)
        let rootDivider = layout.dividerLayouts[rootSplitID]!
        #expect(rootDivider.minRatio < rootDivider.maxRatio)

        let draggedTree = tree.setRatio(rootDivider.maxRatio, for: rootSplitID)
        let draggedLayout = AraLayoutEngine.layout(tree: draggedTree, in: viewport, configuration: config)
        for (_, frame) in draggedLayout.leafFrames {
            #expect(frame.width >= 44 - 0.01)
        }
    }

    @Test("Tight viewport locks ratio proportionally when hard floors overflow")
    func tightViewportLocksRatioProportionally() {
        let twoSplitID = SplitID()
        let twoTree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"), splitID: twoSplitID)

        let config = AraConfiguration(
            dividerThickness: 4,
            minimumPaneSize: CGSize(width: 140, height: 100),
            absoluteMinimumSpan: 44,
            compactOverflowPolicy: .proportionalShrink
        )

        let tightLayout = AraLayoutEngine.layout(tree: twoTree, in: CGSize(width: 64, height: 200), configuration: config)
        let twoDivider = tightLayout.dividerLayouts[twoSplitID]!
        #expect(twoDivider.minRatio == 0.5)
        #expect(twoDivider.maxRatio == 0.5)

        let threeSplitID = SplitID()
        let threeTree = SplitTree(pane: LayoutPane("1"))
            .split(paneID: "1", direction: .trailing, newPane: LayoutPane("2"), splitID: threeSplitID)
            .split(paneID: "2", direction: .trailing, newPane: LayoutPane("3"))

        // availableSpan = 96; firstAbs = 44, secondAbs = 44 + 4 + 44 = 92; total = 136 > 96
        let threeLayout = AraLayoutEngine.layout(tree: threeTree, in: CGSize(width: 100, height: 200), configuration: config)
        let threeDivider = threeLayout.dividerLayouts[threeSplitID]!
        #expect(threeDivider.minRatio == threeDivider.maxRatio)
        #expect(abs(threeDivider.minRatio - (44.0 / 136.0)) < 0.001)
    }

    @Test("Divider hit geometry avoids adjacent pane chrome headers and buttons")
    func dividerHitGeometryAvoidsPaneChrome() {
        let rootSplitID = SplitID()
        let leftSplitID = SplitID()
        let tree = SplitTree(pane: LayoutPane("TL"))
            .split(paneID: "TL", direction: .trailing, newPane: LayoutPane("TR"), splitID: rootSplitID)
            .split(paneID: "TL", direction: .bottom, newPane: LayoutPane("BL"), splitID: leftSplitID)
            .split(paneID: "TR", direction: .bottom, newPane: LayoutPane("BR"))

        let config = AraConfiguration(dividerThickness: 4, dividerHitSlop: 28)
        let layout = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 800, height: 600), configuration: config)

        let blFrame = layout.leafFrames["BL"]!
        let leftHorizontalDivider = layout.dividerLayouts[leftSplitID]!
        let hHit = AraLayoutEngine.dividerHitGeometry(
            for: leftHorizontalDivider,
            in: layout,
            configuration: config,
            showsChrome: true
        )
        #expect(hHit.hitFrame.height >= 28 - 0.01)
        #expect(hHit.hitFrame.maxY <= blFrame.minY + 2.01)

        let hHitNoChrome = AraLayoutEngine.dividerHitGeometry(
            for: leftHorizontalDivider,
            in: layout,
            configuration: config,
            showsChrome: false
        )
        #expect(abs(hHitNoChrome.hitFrame.midY - leftHorizontalDivider.frame.midY) < 0.001)
        #expect(hHitNoChrome.narrowBands.isEmpty)

        let tlFrame = layout.leafFrames["TL"]!
        let rootVerticalDivider = layout.dividerLayouts[rootSplitID]!
        let vHit = AraLayoutEngine.dividerHitGeometry(
            for: rootVerticalDivider,
            in: layout,
            configuration: config,
            showsChrome: true
        )
        let hitPath = DividerHitShape(geometry: vHit)
            .path(in: CGRect(origin: .zero, size: vHit.hitFrame.size))

        let tlButtonPoint = CGPoint(
            x: (rootVerticalDivider.frame.minX - 8) - vHit.hitFrame.minX,
            y: (tlFrame.minY + 15) - vHit.hitFrame.minY
        )
        let blButtonPoint = CGPoint(
            x: (rootVerticalDivider.frame.minX - 8) - vHit.hitFrame.minX,
            y: (blFrame.minY + 15) - vHit.hitFrame.minY
        )
        let tlBodyPoint = CGPoint(
            x: (rootVerticalDivider.frame.minX - 10) - vHit.hitFrame.minX,
            y: (tlFrame.minY + 100) - vHit.hitFrame.minY
        )

        #expect(!hitPath.contains(tlButtonPoint))
        #expect(!hitPath.contains(blButtonPoint))
        #expect(hitPath.contains(tlBodyPoint))
    }

    @Test("Spatial navigation breaks equal-distance ties deterministically in reading order")
    func spatialNeighborTieBreakingIsDeterministic() {
        for i in 0..<10 {
            let tree = SplitTree(pane: LayoutPane("L\(i)"))
                .split(paneID: "L\(i)", direction: .trailing, newPane: LayoutPane("T\(i)"))
                .split(paneID: "T\(i)", direction: .bottom, newPane: LayoutPane("B\(i)"))
            let layout = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 1000, height: 600))
            #expect(AraLayoutEngine.spatialNeighbor(from: "L\(i)", direction: .right, in: layout) == "T\(i)")
        }

        for i in 0..<10 {
            let tree = SplitTree(pane: LayoutPane("U\(i)"))
                .split(paneID: "U\(i)", direction: .bottom, newPane: LayoutPane("BL\(i)"))
                .split(paneID: "BL\(i)", direction: .trailing, newPane: LayoutPane("BR\(i)"))
            let layout = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 1000, height: 600))
            #expect(AraLayoutEngine.spatialNeighbor(from: "U\(i)", direction: .down, in: layout) == "BL\(i)")
        }
    }

    @Test("Drop target hit-testing over dividers resolves deterministically without flickering nil")
    func resolveDropTargetOverDividerDoesNotFlickerNil() {
        let twoTree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"))
        let config = AraConfiguration(dividerThickness: 4, workspaceEdgeDockInset: 20)
        let twoLayout = AraLayoutEngine.layout(tree: twoTree, in: CGSize(width: 1000, height: 600), configuration: config)

        let overDivider = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: "A",
            at: CGPoint(x: 500, y: 300),
            in: twoLayout,
            configuration: config
        )
        #expect(overDivider?.target == .split(targetPaneID: "B", direction: .leading))

        for i in 0..<10 {
            let threeTree = SplitTree(pane: LayoutPane("A\(i)"))
                .split(paneID: "A\(i)", direction: .trailing, newPane: LayoutPane("B\(i)"))
                .split(paneID: "B\(i)", direction: .bottom, newPane: LayoutPane("C\(i)"))
            let threeLayout = AraLayoutEngine.layout(tree: threeTree, in: CGSize(width: 1000, height: 600), configuration: config)
            let overSubDivider = AraLayoutEngine.resolveDropTarget(
                draggedPaneID: "A\(i)",
                at: CGPoint(x: 750, y: 300),
                in: threeLayout,
                configuration: config
            )
            #expect(overSubDivider?.target == .split(targetPaneID: "B\(i)", direction: .bottom))
        }
    }

    @Test("Many splits in tight viewport stay within container bounds")
    func manySplitsInTightViewportStayWithinBounds() {
        var hTree = SplitTree(pane: LayoutPane("0"))
        for i in 1..<20 {
            hTree = hTree.split(paneID: "\(i - 1)", direction: .trailing, newPane: LayoutPane("\(i)"))
        }
        let config = AraConfiguration(dividerThickness: 4, minimumPaneSize: CGSize(width: 100, height: 100), absoluteMinimumSpan: 44)
        let hLayout = AraLayoutEngine.layout(tree: hTree, in: CGSize(width: 50, height: 200), configuration: config)

        for (_, frame) in hLayout.leafFrames {
            #expect(frame.minX >= -0.001)
            #expect(frame.maxX <= 50 + 0.001)
            #expect(frame.width >= 0)
            #expect(frame.minY >= -0.001)
            #expect(frame.maxY <= 200 + 0.001)
            #expect(frame.height >= 0)
        }
        for divider in hLayout.orderedDividers {
            #expect(divider.frame.minX >= -0.001)
            #expect(divider.frame.maxX <= 50 + 0.001)
            #expect(divider.frame.width >= 0)
            #expect(divider.frame.minY >= -0.001)
            #expect(divider.frame.maxY <= 200 + 0.001)
            #expect(divider.frame.height >= 0)
        }

        var vTree = SplitTree(pane: LayoutPane("0"))
        for i in 1..<20 {
            vTree = vTree.split(paneID: "\(i - 1)", direction: .bottom, newPane: LayoutPane("\(i)"))
        }
        let vLayout = AraLayoutEngine.layout(tree: vTree, in: CGSize(width: 200, height: 50), configuration: config)

        for (_, frame) in vLayout.leafFrames {
            #expect(frame.minX >= -0.001)
            #expect(frame.maxX <= 200 + 0.001)
            #expect(frame.width >= 0)
            #expect(frame.minY >= -0.001)
            #expect(frame.maxY <= 50 + 0.001)
            #expect(frame.height >= 0)
        }
        for divider in vLayout.orderedDividers {
            #expect(divider.frame.minX >= -0.001)
            #expect(divider.frame.maxX <= 200 + 0.001)
            #expect(divider.frame.width >= 0)
            #expect(divider.frame.minY >= -0.001)
            #expect(divider.frame.maxY <= 50 + 0.001)
            #expect(divider.frame.height >= 0)
        }
    }

    @Test("Zoomed hidden pane render rect preserves tiled frame under keepAlive")
    func zoomedHiddenPaneRenderRectPreservesTiledFrame() {
        let tree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"), ratio: 0.4)
        let viewport = CGSize(width: 1000, height: 600)

        let unzoomed = AraLayoutEngine.layout(tree: tree, in: viewport)
        let zoomed = AraLayoutEngine.layout(tree: tree, in: viewport, zoomedPaneID: "A")

        let aRect = AraLayoutEngine.paneRenderRect(for: "A", in: zoomed, hiddenFallbackFrames: unzoomed.leafFrames)
        let bRect = AraLayoutEngine.paneRenderRect(for: "B", in: zoomed, hiddenFallbackFrames: unzoomed.leafFrames)
        let bFallbackEmpty = AraLayoutEngine.paneRenderRect(for: "B", in: zoomed)

        #expect(aRect == CGRect(origin: .zero, size: viewport))
        #expect(bRect == unzoomed.leafFrames["B"])
        #expect(bFallbackEmpty == CGRect(origin: .zero, size: viewport))
    }

    @Test("Split axis policy resolves vertical-only on iPhone portrait, horizontal-only on iPhone landscape, and both on iPadOS")
    func resolveAllowedSplitAxesMatchesDeviceAndOrientationPolicy() {
        // iPhone portrait -> vertical only
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .phoneOrientationAdaptive,
                isPhone: true,
                isLandscape: false
            ) == .verticalOnly
        )
        // iPhone landscape -> horizontal only
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .phoneOrientationAdaptive,
                isPhone: true,
                isLandscape: true
            ) == .horizontalOnly
        )
        // iPadOS (not phone) -> unrestricted in both portrait and landscape
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .phoneOrientationAdaptive,
                isPhone: false,
                isLandscape: false
            ) == .both
        )
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .phoneOrientationAdaptive,
                isPhone: false,
                isLandscape: true
            ) == .both
        )
        // Explicit overrides
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .unrestricted,
                isPhone: true,
                isLandscape: false
            ) == .both
        )
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .horizontalOnly,
                isPhone: false,
                isLandscape: false
            ) == .horizontalOnly
        )
        #expect(
            AraLayoutEngine.resolveAllowedSplitAxes(
                policy: .verticalOnly,
                isPhone: false,
                isLandscape: true
            ) == .verticalOnly
        )
    }

    @Test("Drop target hit-testing filters disallowed edge docks while keeping swap and allowed edges")
    func dropTargetRespectsAllowedSplitAxes() {
        let config = AraConfiguration(dividerThickness: 4, dropEdgeZoneFraction: 0.28, workspaceEdgeDockInset: 20)

        // Vertical-only (e.g. iPhone portrait): top/bottom tree
        let vTree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .bottom, newPane: LayoutPane("B"))
        let vLayout = AraLayoutEngine.layout(tree: vTree, in: CGSize(width: 390, height: 800), configuration: config)

        // Leading edge of B (horizontal) is filtered out -> resolves to swap
        let leadingOnB = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: "A",
            at: CGPoint(x: 30, y: 600),
            in: vLayout,
            configuration: config,
            allowedSplitAxes: .verticalOnly
        )
        #expect(leadingOnB?.target == .swap(targetPaneID: "B"))

        // Outer left edge (horizontal) is filtered out; outer bottom edge is allowed
        let outerBottom = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: "A",
            at: CGPoint(x: 10, y: 792),
            in: vLayout,
            configuration: config,
            allowedSplitAxes: .verticalOnly
        )
        #expect(outerBottom?.target == .workspaceEdge(direction: .bottom))

        // Bottom edge of B (vertical) is allowed
        let bottomOnB = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: "A",
            at: CGPoint(x: 195, y: 750),
            in: vLayout,
            configuration: config,
            allowedSplitAxes: .verticalOnly
        )
        #expect(bottomOnB?.target == .split(targetPaneID: "B", direction: .bottom))

        // Horizontal-only (e.g. iPhone landscape): leading/trailing tree
        let hTree = SplitTree(pane: LayoutPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: LayoutPane("B"))
        let hLayout = AraLayoutEngine.layout(tree: hTree, in: CGSize(width: 844, height: 390), configuration: config)

        let topOnB = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: "A",
            at: CGPoint(x: 630, y: 30),
            in: hLayout,
            configuration: config,
            allowedSplitAxes: .horizontalOnly
        )
        #expect(topOnB?.target == .swap(targetPaneID: "B"))

        let trailingOnB = AraLayoutEngine.resolveDropTarget(
            draggedPaneID: "A",
            at: CGPoint(x: 800, y: 195),
            in: hLayout,
            configuration: config,
            allowedSplitAxes: .horizontalOnly
        )
        #expect(trailingOnB?.target == .split(targetPaneID: "B", direction: .trailing))
    }

    @Test("Configuration clamps dividerHitSlop against clamped dividerThickness")
    func configurationClampsDividerHitSlopAgainstClampedThickness() {
        let zeroConfig = AraConfiguration(dividerThickness: 0, dividerHitSlop: 0)
        #expect(zeroConfig.dividerThickness == 1)
        #expect(zeroConfig.dividerHitSlop == 1)

        let negativeConfig = AraConfiguration(dividerThickness: -4, dividerHitSlop: -2)
        #expect(negativeConfig.dividerThickness == 1)
        #expect(negativeConfig.dividerHitSlop == 1)
    }

    @Test("Layout handles deep skewed split chains without overflow")
    func layoutHandlesDeepSkewedSplitChain() {
        var tree = SplitTree(pane: LayoutPane("0"))
        for i in 1..<120 {
            let direction: SplitDirection = i.isMultiple(of: 2) ? .trailing : .bottom
            tree = tree.split(paneID: "\(i - 1)", direction: direction, newPane: LayoutPane("\(i)"))
        }
        let layout = AraLayoutEngine.layout(tree: tree, in: CGSize(width: 1200, height: 600))
        #expect(layout.leafFrames.count == 120)
        #expect(layout.orderedDividers.count == 119)
        for (_, frame) in layout.leafFrames {
            #expect(frame.width.isFinite && frame.height.isFinite)
            #expect(frame.minX >= -0.001 && frame.maxX <= 1200.001)
            #expect(frame.minY >= -0.001 && frame.maxY <= 600.001)
        }
    }
}
