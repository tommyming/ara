import CoreGraphics
import Foundation

/// Result of resolving an interactive divider drag ratio against bounds and snap points.
public struct DragRatioResolution: Equatable, Sendable {
    public let ratio: CGFloat
    public let snappedTo: CGFloat?
    public let hitBoundary: Bool

    public init(ratio: CGFloat, snappedTo: CGFloat?, hitBoundary: Bool) {
        self.ratio = ratio
        self.snappedTo = snappedTo
        self.hitBoundary = hitBoundary
    }
}

/// Result of hit-testing a touch location during a pane drag-and-drop gesture.
public struct DropTargetResolution<PaneID: Hashable & Sendable>: Equatable, Sendable {
    public let target: AraDropTarget<PaneID>
    public let previewRect: CGRect

    public init(target: AraDropTarget<PaneID>, previewRect: CGRect) {
        self.target = target
        self.previewRect = previewRect
    }
}

/// Hit-test geometry for a split divider, avoiding pane chrome headers and buttons.
internal struct DividerHitGeometry: Equatable, Sendable {
    let hitFrame: CGRect
    let visualFrame: CGRect
    let axis: SplitAxis
    /// Y-intervals (in `hitFrame`-local coordinates) where a vertical divider narrows to avoid pane chrome.
    let narrowBands: [ClosedRange<CGFloat>]
}

/// Pure, stateless geometry solver for `SplitTree` layouts, divider snapping,
/// drag-and-drop hit-testing, and spatial focus navigation.
public enum AraLayoutEngine {
    /// Default split ratio used when docking a pane along an outer workspace edge.
    internal static let workspaceEdgeDockRatio: CGFloat = 0.34

    /// Resolves which split axes are permitted for the current device idiom and orientation.
    public static func resolveAllowedSplitAxes(
        policy: AraSplitAxisPolicy,
        isPhone: Bool,
        isLandscape: Bool
    ) -> AraAllowedSplitAxes {
        switch policy {
        case .phoneOrientationAdaptive:
            guard isPhone else { return .both }
            return isLandscape ? .horizontalOnly : .verticalOnly
        case .unrestricted:
            return .both
        case .horizontalOnly:
            return .horizontalOnly
        case .verticalOnly:
            return .verticalOnly
        }
    }

    /// Computes the minimum size required to render `node` while satisfying `configuration.minimumPaneSize`.
    public static func minimumSize<Pane: Identifiable & Hashable & Sendable>(
        of node: SplitNode<Pane>,
        configuration: AraConfiguration = .default
    ) -> CGSize where Pane.ID: Sendable {
        subtreeMinimumSize(
            of: node,
            leafMinimum: configuration.minimumPaneSize,
            dividerThickness: configuration.dividerThickness
        )
    }

    private static func absoluteMinimumSize<Pane: Identifiable & Hashable & Sendable>(
        of node: SplitNode<Pane>,
        configuration: AraConfiguration
    ) -> CGSize where Pane.ID: Sendable {
        let floorSize = CGSize(
            width: min(configuration.absoluteMinimumSpan, configuration.minimumPaneSize.width),
            height: min(configuration.absoluteMinimumSpan, configuration.minimumPaneSize.height)
        )
        return subtreeMinimumSize(
            of: node,
            leafMinimum: floorSize,
            dividerThickness: configuration.dividerThickness
        )
    }

    private static func subtreeMinimumSize<Pane: Identifiable & Hashable & Sendable>(
        of node: SplitNode<Pane>,
        leafMinimum: CGSize,
        dividerThickness: CGFloat
    ) -> CGSize where Pane.ID: Sendable {
        switch node {
        case .leaf:
            return leafMinimum

        case .split(_, let axis, _, let first, let second):
            let firstMin = subtreeMinimumSize(of: first, leafMinimum: leafMinimum, dividerThickness: dividerThickness)
            let secondMin = subtreeMinimumSize(of: second, leafMinimum: leafMinimum, dividerThickness: dividerThickness)
            switch axis {
            case .horizontal:
                return CGSize(
                    width: firstMin.width + dividerThickness + secondMin.width,
                    height: max(firstMin.height, secondMin.height)
                )
            case .vertical:
                return CGSize(
                    width: max(firstMin.width, secondMin.width),
                    height: firstMin.height + dividerThickness + secondMin.height
                )
            }
        }
    }

    /// Computes all leaf frames and divider layouts for `tree` inside `viewportSize`.
    public static func layout<Pane: Identifiable & Hashable & Sendable>(
        tree: SplitTree<Pane>,
        in viewportSize: CGSize,
        configuration: AraConfiguration = .default,
        zoomedPaneID: Pane.ID? = nil
    ) -> LayoutResult<Pane.ID> where Pane.ID: Sendable {
        guard viewportSize.width > 0, viewportSize.height > 0, let root = tree.root else {
            return .empty
        }

        let measured = measure(
            node: root,
            leafMin: configuration.minimumPaneSize,
            leafAbs: absoluteLeafMinimum(for: configuration),
            dividerThickness: configuration.dividerThickness
        )
        let requiredMin = measured.minSize

        // Zoom mode: zoomed pane takes the entire viewport and dividers are suppressed.
        if let zoomedPaneID, tree.contains(paneID: zoomedPaneID) {
            let fullRect = CGRect(origin: .zero, size: viewportSize)
            return LayoutResult(
                canvasSize: viewportSize,
                leafFrames: [zoomedPaneID: fullRect],
                dividerLayouts: [:],
                orderedDividers: [],
                requiredMinimumSize: requiredMin
            )
        }

        let canvasSize: CGSize
        switch configuration.compactOverflowPolicy {
        case .scrollableCanvas:
            canvasSize = CGSize(
                width: max(viewportSize.width, requiredMin.width),
                height: max(viewportSize.height, requiredMin.height)
            )
        case .proportionalShrink, .focusedOnly:
            canvasSize = viewportSize
        }

        var leafFrames: [Pane.ID: CGRect] = [:]
        var dividerLayouts: [SplitID: DividerLayout] = [:]
        var orderedDividers: [DividerLayout] = []

        solve(
            node: measured,
            rect: CGRect(origin: .zero, size: canvasSize),
            configuration: configuration,
            leafFrames: &leafFrames,
            dividerLayouts: &dividerLayouts,
            orderedDividers: &orderedDividers
        )

        return LayoutResult(
            canvasSize: canvasSize,
            leafFrames: leafFrames,
            dividerLayouts: dividerLayouts,
            orderedDividers: orderedDividers,
            requiredMinimumSize: requiredMin
        )
    }

    /// Clamps `rawRatio` to `minRatio...maxRatio` and applies magnetic snapping if close to a snap ratio.
    public static func resolveDragRatio(
        rawRatio: CGFloat,
        minRatio: CGFloat,
        maxRatio: CGFloat,
        configuration: AraConfiguration = .default
    ) -> DragRatioResolution {
        let low = min(minRatio, maxRatio)
        let high = max(minRatio, maxRatio)

        let clamped = min(max(rawRatio, low), high)
        let hitBoundary = (rawRatio <= low) || (rawRatio >= high)

        if !hitBoundary, configuration.snapThreshold > 0, !configuration.snapRatios.isEmpty {
            var bestSnap: CGFloat?
            var bestDistance = configuration.snapThreshold

            for candidate in configuration.snapRatios where candidate >= low && candidate <= high {
                let distance = abs(clamped - candidate)
                if distance <= bestDistance {
                    bestDistance = distance
                    bestSnap = candidate
                }
            }

            if let snapped = bestSnap {
                return DragRatioResolution(ratio: snapped, snappedTo: snapped, hitBoundary: false)
            }
        }

        return DragRatioResolution(ratio: clamped, snappedTo: nil, hitBoundary: hitBoundary)
    }

    /// Hit-tests a finger/pointer position during pane drag-and-drop into either an outer workspace edge dock,
    /// a 4-edge split dock on a sibling pane, or a center swap on a sibling pane.
    public static func resolveDropTarget<PaneID: Hashable & Sendable>(
        draggedPaneID: PaneID,
        at location: CGPoint,
        in layout: LayoutResult<PaneID>,
        configuration: AraConfiguration = .default,
        allowedSplitAxes: AraAllowedSplitAxes = .both
    ) -> DropTargetResolution<PaneID>? {
        guard layout.leafFrames.count >= 2 else { return nil }
        let workspaceRect = CGRect(origin: .zero, size: layout.canvasSize)
        guard workspaceRect.contains(location) else { return nil }

        // Dropping or hovering back over the dragged pane itself cleanly cancels / produces no target.
        if let selfFrame = layout.leafFrames[draggedPaneID], selfFrame.contains(location) {
            return nil
        }

        // 1. Check outer workspace edge docking when dragging near the workspace boundary.
        let inset = configuration.workspaceEdgeDockInset
        if inset > 0 {
            let edgeDistances: [(SplitDirection, CGFloat)] = [
                (.leading, location.x - workspaceRect.minX),
                (.trailing, workspaceRect.maxX - location.x),
                (.top, location.y - workspaceRect.minY),
                (.bottom, workspaceRect.maxY - location.y),
            ].filter { allowedSplitAxes.allows($0.0) }

            if let nearest = edgeDistances.min(by: { $0.1 < $1.1 }), nearest.1 <= inset {
                let preview = workspaceEdgePreviewRect(for: nearest.0, in: workspaceRect)
                return DropTargetResolution(
                    target: .workspaceEdge(direction: nearest.0),
                    previewRect: preview
                )
            }
        }

        // 2. Find the sibling leaf pane containing `location`, or nearest across a divider gap.
        guard let (targetPaneID, targetRect) = dropTargetLeaf(
            for: draggedPaneID,
            at: location,
            in: layout,
            dividerThickness: configuration.dividerThickness
        ) else {
            return nil
        }

        guard targetRect.width > 0, targetRect.height > 0 else {
            return DropTargetResolution(
                target: .swap(targetPaneID: targetPaneID),
                previewRect: targetRect
            )
        }

        // 3. Classify into allowed outer edge split zones (with diagonal corner tie-breaking) or center swap.
        let relX = min(max((location.x - targetRect.minX) / targetRect.width, 0), 1)
        let relY = min(max((location.y - targetRect.minY) / targetRect.height, 0), 1)

        let edgeCandidates: [(SplitDirection, CGFloat)] = [
            (.leading, relX),
            (.trailing, 1 - relX),
            (.top, relY),
            (.bottom, 1 - relY),
        ].filter { allowedSplitAxes.allows($0.0) }

        if let closestEdge = edgeCandidates.min(by: { $0.1 < $1.1 }),
           closestEdge.1 <= configuration.dropEdgeZoneFraction {
            let preview = splitPreviewRect(for: closestEdge.0, in: targetRect)
            return DropTargetResolution(
                target: .split(targetPaneID: targetPaneID, direction: closestEdge.0),
                previewRect: preview
            )
        }

        return DropTargetResolution(
            target: .swap(targetPaneID: targetPaneID),
            previewRect: targetRect
        )
    }

    /// Finds the best spatial neighbor pane in `direction` starting from `paneID` using computed frames.
    public static func spatialNeighbor<PaneID: Hashable & Sendable>(
        from paneID: PaneID,
        direction: FocusDirection,
        in layout: LayoutResult<PaneID>
    ) -> PaneID? {
        guard let origin = layout.leafFrames[paneID] else { return nil }
        let originCenter = CGPoint(x: origin.midX, y: origin.midY)

        var bestCandidate: (id: PaneID, rect: CGRect, primaryGap: CGFloat, centerDistance: CGFloat)?

        for (candidateID, rect) in layout.leafFrames where candidateID != paneID {
            let primaryGap: CGFloat
            let crossOverlap: CGFloat

            switch direction {
            case .left:
                guard rect.maxX <= origin.minX + 1 else { continue }
                primaryGap = max(0, origin.minX - rect.maxX)
                crossOverlap = min(origin.maxY, rect.maxY) - max(origin.minY, rect.minY)
            case .right:
                guard rect.minX >= origin.maxX - 1 else { continue }
                primaryGap = max(0, rect.minX - origin.maxX)
                crossOverlap = min(origin.maxY, rect.maxY) - max(origin.minY, rect.minY)
            case .up:
                guard rect.maxY <= origin.minY + 1 else { continue }
                primaryGap = max(0, origin.minY - rect.maxY)
                crossOverlap = min(origin.maxX, rect.maxX) - max(origin.minX, rect.minX)
            case .down:
                guard rect.minY >= origin.maxY - 1 else { continue }
                primaryGap = max(0, rect.minY - origin.maxY)
                crossOverlap = min(origin.maxX, rect.maxX) - max(origin.minX, rect.minX)
            }

            // Require some orthogonal projection overlap (or fall back only if none overlap).
            guard crossOverlap > 0 else { continue }

            let candidateCenter = CGPoint(x: rect.midX, y: rect.midY)
            let dx = candidateCenter.x - originCenter.x
            let dy = candidateCenter.y - originCenter.y
            let distance = hypot(dx, dy)

            if let currentBest = bestCandidate {
                let isBetterGap = primaryGap < currentBest.primaryGap - 0.5
                let isTiedGap = abs(primaryGap - currentBest.primaryGap) <= 0.5
                let isBetterDistance = distance < currentBest.centerDistance - 0.5
                let isTiedDistance = abs(distance - currentBest.centerDistance) <= 0.5
                let isEarlierTie = isEarlierInReadingOrder(rect, currentBest.rect, lhsID: candidateID, rhsID: currentBest.id)

                if isBetterGap || (isTiedGap && (isBetterDistance || (isTiedDistance && isEarlierTie))) {
                    bestCandidate = (candidateID, rect, primaryGap, distance)
                }
            } else {
                bestCandidate = (candidateID, rect, primaryGap, distance)
            }
        }

        return bestCandidate?.id
    }

    /// Resolves the render frame for a leaf pane, preserving a hidden pane's tiled frame during zoom.
    internal static func paneRenderRect<PaneID: Hashable & Sendable>(
        for paneID: PaneID,
        in layout: LayoutResult<PaneID>,
        hiddenFallbackFrames: [PaneID: CGRect] = [:]
    ) -> CGRect {
        layout.leafFrames[paneID]
            ?? hiddenFallbackFrames[paneID]
            ?? CGRect(origin: .zero, size: layout.canvasSize)
    }

    private static func dropTargetLeaf<PaneID: Hashable & Sendable>(
        for draggedPaneID: PaneID,
        at location: CGPoint,
        in layout: LayoutResult<PaneID>,
        dividerThickness: CGFloat
    ) -> (PaneID, CGRect)? {
        var containingBest: (id: PaneID, rect: CGRect)?
        for (key, rect) in layout.leafFrames where key != draggedPaneID && rect.contains(location) {
            if let current = containingBest {
                if isEarlierInReadingOrder(rect, current.rect, lhsID: key, rhsID: current.id) {
                    containingBest = (key, rect)
                }
            } else {
                containingBest = (key, rect)
            }
        }
        if let containingBest {
            return (containingBest.id, containingBest.rect)
        }

        let maxGapDistance = max(dividerThickness, 1) + 1
        var nearestBest: (id: PaneID, rect: CGRect, distance: CGFloat)?
        for (key, rect) in layout.leafFrames where key != draggedPaneID {
            let dx = max(rect.minX - location.x, 0, location.x - rect.maxX)
            let dy = max(rect.minY - location.y, 0, location.y - rect.maxY)
            let distance = hypot(dx, dy)
            guard distance <= maxGapDistance else { continue }

            if let current = nearestBest {
                let isCloser = distance < current.distance - 0.5
                let isTied = abs(distance - current.distance) <= 0.5
                let isEarlierTie = isEarlierInReadingOrder(rect, current.rect, lhsID: key, rhsID: current.id)
                if isCloser || (isTied && isEarlierTie) {
                    nearestBest = (key, rect, distance)
                }
            } else {
                nearestBest = (key, rect, distance)
            }
        }

        return nearestBest.map { ($0.id, $0.rect) }
    }

    private static func isEarlierInReadingOrder<PaneID>(
        _ lhs: CGRect,
        _ rhs: CGRect,
        lhsID: PaneID,
        rhsID: PaneID
    ) -> Bool {
        if abs(lhs.minY - rhs.minY) > 0.5 {
            return lhs.minY < rhs.minY
        }
        if abs(lhs.minX - rhs.minX) > 0.5 {
            return lhs.minX < rhs.minX
        }
        return String(describing: lhsID) < String(describing: rhsID)
    }

    /// Computes divider touch hit-slop bounds and chrome-avoidance narrow bands.
    internal static func dividerHitGeometry<PaneID: Hashable & Sendable>(
        for divider: DividerLayout,
        in layout: LayoutResult<PaneID>,
        configuration: AraConfiguration,
        showsChrome: Bool,
        chromeHeaderHeight: CGFloat = 30
    ) -> DividerHitGeometry {
        switch divider.axis {
        case .vertical:
            let hitHeight = max(divider.frame.height, configuration.dividerHitSlop)
            let totalExtra = hitHeight - divider.frame.height
            guard showsChrome, totalExtra > 0 else {
                let halfExtra = totalExtra / 2
                let hitFrame = CGRect(
                    x: divider.frame.minX,
                    y: divider.frame.minY - halfExtra,
                    width: divider.frame.width,
                    height: hitHeight
                )
                return DividerHitGeometry(
                    hitFrame: hitFrame,
                    visualFrame: divider.frame,
                    axis: divider.axis,
                    narrowBands: []
                )
            }

            // Cap downward overhang to 2pt so a horizontal divider never intercepts the lower pane's chrome bar.
            let maxBelow = min(totalExtra / 2, 2)
            let desiredAbove = totalExtra - maxBelow
            let upperLeaves = layout.leafFrames.values.filter { leaf in
                abs(leaf.maxY - divider.frame.minY) <= 1 &&
                    min(leaf.maxX, divider.frame.maxX) - max(leaf.minX, divider.frame.minX) > 0
            }
            let upperChromeFloor = upperLeaves
                .map { $0.minY + min(chromeHeaderHeight, $0.height) }
                .max() ?? divider.containerRect.minY
            let hitMinY = max(divider.frame.minY - desiredAbove, min(upperChromeFloor, divider.frame.minY))
            let hitMaxY = divider.frame.maxY + maxBelow
            let hitFrame = CGRect(
                x: divider.frame.minX,
                y: hitMinY,
                width: divider.frame.width,
                height: max(hitMaxY - hitMinY, divider.frame.height)
            )
            return DividerHitGeometry(
                hitFrame: hitFrame,
                visualFrame: divider.frame,
                axis: divider.axis,
                narrowBands: []
            )

        case .horizontal:
            let hitWidth = max(divider.frame.width, configuration.dividerHitSlop)
            let halfExtra = (hitWidth - divider.frame.width) / 2
            let hitFrame = CGRect(
                x: divider.frame.minX - halfExtra,
                y: divider.frame.minY,
                width: hitWidth,
                height: divider.frame.height
            )
            guard showsChrome, halfExtra > 2 else {
                return DividerHitGeometry(
                    hitFrame: hitFrame,
                    visualFrame: divider.frame,
                    axis: divider.axis,
                    narrowBands: []
                )
            }

            let touchingLeaves = layout.leafFrames.values.filter { leaf in
                let touchesLeft = abs(leaf.maxX - divider.frame.minX) <= 1
                let touchesRight = abs(leaf.minX - divider.frame.maxX) <= 1
                let verticalOverlap = min(leaf.maxY, divider.frame.maxY) - max(leaf.minY, divider.frame.minY)
                return (touchesLeft || touchesRight) && verticalOverlap > 0
            }

            let rawBands: [ClosedRange<CGFloat>] = touchingLeaves.compactMap { leaf in
                let headerBottom = leaf.minY + min(chromeHeaderHeight, leaf.height)
                let start = max(divider.frame.minY, leaf.minY) - hitFrame.minY
                let end = min(divider.frame.maxY, headerBottom) - hitFrame.minY
                guard start < end else { return nil }
                return start...end
            }
            let sorted = rawBands.sorted { $0.lowerBound < $1.lowerBound }
            var merged: [ClosedRange<CGFloat>] = []
            for band in sorted {
                if let last = merged.last, band.lowerBound <= last.upperBound {
                    merged[merged.count - 1] = last.lowerBound...max(last.upperBound, band.upperBound)
                } else {
                    merged.append(band)
                }
            }

            return DividerHitGeometry(
                hitFrame: hitFrame,
                visualFrame: divider.frame,
                axis: divider.axis,
                narrowBands: merged
            )
        }
    }

    // MARK: - Private Recursive Layout Solver

    private indirect enum MeasuredNode<Pane: Identifiable & Hashable & Sendable> where Pane.ID: Sendable {
        case leaf(Pane, minSize: CGSize, absSize: CGSize)
        case split(
            id: SplitID,
            axis: SplitAxis,
            ratio: CGFloat,
            first: MeasuredNode<Pane>,
            second: MeasuredNode<Pane>,
            minSize: CGSize,
            absSize: CGSize
        )

        var minSize: CGSize {
            switch self {
            case .leaf(_, let minSize, _), .split(_, _, _, _, _, let minSize, _):
                minSize
            }
        }

        var absSize: CGSize {
            switch self {
            case .leaf(_, _, let absSize), .split(_, _, _, _, _, _, let absSize):
                absSize
            }
        }
    }

    private static func absoluteLeafMinimum(for configuration: AraConfiguration) -> CGSize {
        CGSize(
            width: min(configuration.absoluteMinimumSpan, configuration.minimumPaneSize.width),
            height: min(configuration.absoluteMinimumSpan, configuration.minimumPaneSize.height)
        )
    }

    private static func combineMinimumSizes(
        _ first: CGSize,
        _ second: CGSize,
        axis: SplitAxis,
        dividerThickness: CGFloat
    ) -> CGSize {
        switch axis {
        case .horizontal:
            CGSize(
                width: first.width + dividerThickness + second.width,
                height: max(first.height, second.height)
            )
        case .vertical:
            CGSize(
                width: max(first.width, second.width),
                height: first.height + dividerThickness + second.height
            )
        }
    }

    private static func measure<Pane: Identifiable & Hashable & Sendable>(
        node: SplitNode<Pane>,
        leafMin: CGSize,
        leafAbs: CGSize,
        dividerThickness: CGFloat
    ) -> MeasuredNode<Pane> where Pane.ID: Sendable {
        switch node {
        case .leaf(let pane):
            return .leaf(pane, minSize: leafMin, absSize: leafAbs)
        case .split(let id, let axis, let ratio, let first, let second):
            let measuredFirst = measure(node: first, leafMin: leafMin, leafAbs: leafAbs, dividerThickness: dividerThickness)
            let measuredSecond = measure(node: second, leafMin: leafMin, leafAbs: leafAbs, dividerThickness: dividerThickness)
            let minSize = combineMinimumSizes(measuredFirst.minSize, measuredSecond.minSize, axis: axis, dividerThickness: dividerThickness)
            let absSize = combineMinimumSizes(measuredFirst.absSize, measuredSecond.absSize, axis: axis, dividerThickness: dividerThickness)
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: measuredFirst,
                second: measuredSecond,
                minSize: minSize,
                absSize: absSize
            )
        }
    }

    private static func solve<Pane: Identifiable & Hashable & Sendable>(
        node: MeasuredNode<Pane>,
        rect: CGRect,
        configuration: AraConfiguration,
        leafFrames: inout [Pane.ID: CGRect],
        dividerLayouts: inout [SplitID: DividerLayout],
        orderedDividers: inout [DividerLayout]
    ) where Pane.ID: Sendable {
        switch node {
        case .leaf(let pane, _, _):
            leafFrames[pane.id] = rect

        case .split(let id, let axis, let storedRatio, let first, let second, _, _):
            let thickness = configuration.dividerThickness
            let totalSpan = axis == .horizontal ? rect.width : rect.height
            let effectiveThickness = min(thickness, max(totalSpan, 0))
            let availableSpan = max(totalSpan - effectiveThickness, 0)

            let firstMinSize = first.minSize
            let secondMinSize = second.minSize
            let firstMinSpan = axis == .horizontal ? firstMinSize.width : firstMinSize.height
            let secondMinSpan = axis == .horizontal ? secondMinSize.width : secondMinSize.height

            let firstAbsSize = first.absSize
            let secondAbsSize = second.absSize
            let firstAbsSpan = axis == .horizontal ? firstAbsSize.width : firstAbsSize.height
            let secondAbsSpan = axis == .horizontal ? secondAbsSize.width : secondAbsSize.height

            let (minRatio, maxRatio) = ratioBounds(
                availableSpan: availableSpan,
                firstMinSpan: firstMinSpan,
                secondMinSpan: secondMinSpan,
                firstAbsoluteMinSpan: firstAbsSpan,
                secondAbsoluteMinSpan: secondAbsSpan
            )

            let effectiveRatio = min(max(storedRatio, minRatio), maxRatio)
            let firstSpan = availableSpan * effectiveRatio
            let secondSpan = max(availableSpan - firstSpan, 0)

            let firstRect: CGRect
            let dividerRect: CGRect
            let secondRect: CGRect

            switch axis {
            case .horizontal:
                firstRect = CGRect(x: rect.minX, y: rect.minY, width: firstSpan, height: rect.height)
                dividerRect = CGRect(x: rect.minX + firstSpan, y: rect.minY, width: effectiveThickness, height: rect.height)
                secondRect = CGRect(
                    x: rect.minX + firstSpan + effectiveThickness,
                    y: rect.minY,
                    width: secondSpan,
                    height: rect.height
                )
            case .vertical:
                firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstSpan)
                dividerRect = CGRect(x: rect.minX, y: rect.minY + firstSpan, width: rect.width, height: effectiveThickness)
                secondRect = CGRect(
                    x: rect.minX,
                    y: rect.minY + firstSpan + effectiveThickness,
                    width: rect.width,
                    height: secondSpan
                )
            }

            let divider = DividerLayout(
                splitID: id,
                frame: dividerRect,
                containerRect: rect,
                axis: axis,
                ratio: effectiveRatio,
                minRatio: minRatio,
                maxRatio: maxRatio
            )
            dividerLayouts[id] = divider
            orderedDividers.append(divider)

            solve(
                node: first,
                rect: firstRect,
                configuration: configuration,
                leafFrames: &leafFrames,
                dividerLayouts: &dividerLayouts,
                orderedDividers: &orderedDividers
            )
            solve(
                node: second,
                rect: secondRect,
                configuration: configuration,
                leafFrames: &leafFrames,
                dividerLayouts: &dividerLayouts,
                orderedDividers: &orderedDividers
            )
        }
    }

    private static func ratioBounds(
        availableSpan: CGFloat,
        firstMinSpan: CGFloat,
        secondMinSpan: CGFloat,
        firstAbsoluteMinSpan: CGFloat,
        secondAbsoluteMinSpan: CGFloat
    ) -> (minRatio: CGFloat, maxRatio: CGFloat) {
        guard availableSpan > 0 else {
            return (0.5, 0.5)
        }

        let requiredTotal = firstMinSpan + secondMinSpan
        if availableSpan >= requiredTotal {
            let minR = min(max(firstMinSpan / availableSpan, 0.05), 0.95)
            let maxR = min(max(1 - (secondMinSpan / availableSpan), 0.05), 0.95)
            if minR <= maxR {
                return (minR, maxR)
            }
            let midpoint = (minR + maxR) / 2
            return (midpoint, midpoint)
        }

        // Compact overflow (.proportionalShrink): compress preferred minimums down to the subtree's
        // nested hard floor (`absoluteMinimumSpan` per leaf + dividers) before locking proportionally.
        let requiredAbsoluteTotal = firstAbsoluteMinSpan + secondAbsoluteMinSpan
        if availableSpan >= requiredAbsoluteTotal {
            let minR = min(max(firstAbsoluteMinSpan / availableSpan, 0.05), 0.95)
            let maxR = min(max(1 - (secondAbsoluteMinSpan / availableSpan), 0.05), 0.95)
            if minR <= maxR {
                return (minR, maxR)
            }
            let midpoint = (minR + maxR) / 2
            return (midpoint, midpoint)
        }

        let proportion = requiredAbsoluteTotal > 0 ? (firstAbsoluteMinSpan / requiredAbsoluteTotal) : 0.5
        let safeProp = min(max(proportion, 0.05), 0.95)
        return (safeProp, safeProp)
    }

    private static func splitPreviewRect(for direction: SplitDirection, in targetRect: CGRect) -> CGRect {
        switch direction {
        case .leading:
            return CGRect(
                x: targetRect.minX,
                y: targetRect.minY,
                width: targetRect.width * 0.5,
                height: targetRect.height
            )
        case .trailing:
            return CGRect(
                x: targetRect.minX + targetRect.width * 0.5,
                y: targetRect.minY,
                width: targetRect.width * 0.5,
                height: targetRect.height
            )
        case .top:
            return CGRect(
                x: targetRect.minX,
                y: targetRect.minY,
                width: targetRect.width,
                height: targetRect.height * 0.5
            )
        case .bottom:
            return CGRect(
                x: targetRect.minX,
                y: targetRect.minY + targetRect.height * 0.5,
                width: targetRect.width,
                height: targetRect.height * 0.5
            )
        }
    }

    private static func workspaceEdgePreviewRect(for direction: SplitDirection, in workspaceRect: CGRect) -> CGRect {
        let stripFraction = workspaceEdgeDockRatio
        switch direction {
        case .leading:
            return CGRect(
                x: workspaceRect.minX,
                y: workspaceRect.minY,
                width: workspaceRect.width * stripFraction,
                height: workspaceRect.height
            )
        case .trailing:
            return CGRect(
                x: workspaceRect.maxX - workspaceRect.width * stripFraction,
                y: workspaceRect.minY,
                width: workspaceRect.width * stripFraction,
                height: workspaceRect.height
            )
        case .top:
            return CGRect(
                x: workspaceRect.minX,
                y: workspaceRect.minY,
                width: workspaceRect.width,
                height: workspaceRect.height * stripFraction
            )
        case .bottom:
            return CGRect(
                x: workspaceRect.minX,
                y: workspaceRect.maxY - workspaceRect.height * stripFraction,
                width: workspaceRect.width,
                height: workspaceRect.height * stripFraction
            )
        }
    }
}
