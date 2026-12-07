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

/// Pure, stateless geometry solver for `SplitTree` layouts, divider snapping,
/// drag-and-drop hit-testing, and spatial focus navigation.
public enum AraLayoutEngine {
    /// Computes the minimum size required to render `node` while satisfying `configuration.minimumPaneSize`.
    public static func minimumSize<Pane: Identifiable & Hashable & Sendable>(
        of node: SplitNode<Pane>,
        configuration: AraConfiguration = .default
    ) -> CGSize where Pane.ID: Sendable {
        switch node {
        case .leaf:
            return configuration.minimumPaneSize

        case .split(_, let axis, _, let first, let second):
            let firstMin = minimumSize(of: first, configuration: configuration)
            let secondMin = minimumSize(of: second, configuration: configuration)
            let thickness = configuration.dividerThickness
            switch axis {
            case .horizontal:
                return CGSize(
                    width: firstMin.width + thickness + secondMin.width,
                    height: max(firstMin.height, secondMin.height)
                )
            case .vertical:
                return CGSize(
                    width: max(firstMin.width, secondMin.width),
                    height: firstMin.height + thickness + secondMin.height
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

        let requiredMin = minimumSize(of: root, configuration: configuration)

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
            node: root,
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
        configuration: AraConfiguration = .default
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
            ]
            if let nearest = edgeDistances.min(by: { $0.1 < $1.1 }), nearest.1 <= inset {
                let preview = workspaceEdgePreviewRect(for: nearest.0, in: workspaceRect)
                return DropTargetResolution(
                    target: .workspaceEdge(direction: nearest.0),
                    previewRect: preview
                )
            }
        }

        // 2. Find the sibling leaf pane containing `location`.
        guard let (targetPaneID, targetRect) = layout.leafFrames.first(where: { key, rect in
            key != draggedPaneID && rect.contains(location)
        }) else {
            return nil
        }

        guard targetRect.width > 0, targetRect.height > 0 else {
            return DropTargetResolution(
                target: .swap(targetPaneID: targetPaneID),
                previewRect: targetRect
            )
        }

        // 3. Classify into 4 outer edge split zones (with diagonal corner tie-breaking) or center swap.
        let relX = (location.x - targetRect.minX) / targetRect.width
        let relY = (location.y - targetRect.minY) / targetRect.height

        let edgeCandidates: [(SplitDirection, CGFloat)] = [
            (.leading, relX),
            (.trailing, 1 - relX),
            (.top, relY),
            (.bottom, 1 - relY),
        ]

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

        var bestCandidate: (id: PaneID, primaryGap: CGFloat, centerDistance: CGFloat)?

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
                if primaryGap < currentBest.primaryGap - 0.5 ||
                    (abs(primaryGap - currentBest.primaryGap) <= 0.5 && distance < currentBest.centerDistance) {
                    bestCandidate = (candidateID, primaryGap, distance)
                }
            } else {
                bestCandidate = (candidateID, primaryGap, distance)
            }
        }

        return bestCandidate?.id
    }

    // MARK: - Private Recursive Layout Solver

    private static func solve<Pane: Identifiable & Hashable & Sendable>(
        node: SplitNode<Pane>,
        rect: CGRect,
        configuration: AraConfiguration,
        leafFrames: inout [Pane.ID: CGRect],
        dividerLayouts: inout [SplitID: DividerLayout],
        orderedDividers: inout [DividerLayout]
    ) where Pane.ID: Sendable {
        switch node {
        case .leaf(let pane):
            leafFrames[pane.id] = rect

        case .split(let id, let axis, let storedRatio, let first, let second):
            let thickness = configuration.dividerThickness
            let totalSpan = axis == .horizontal ? rect.width : rect.height
            let availableSpan = max(totalSpan - thickness, 0)

            let firstMinSize = minimumSize(of: first, configuration: configuration)
            let secondMinSize = minimumSize(of: second, configuration: configuration)
            let firstMinSpan = axis == .horizontal ? firstMinSize.width : firstMinSize.height
            let secondMinSpan = axis == .horizontal ? secondMinSize.width : secondMinSize.height

            let (minRatio, maxRatio) = ratioBounds(
                availableSpan: availableSpan,
                firstMinSpan: firstMinSpan,
                secondMinSpan: secondMinSpan,
                absoluteMinimumSpan: configuration.absoluteMinimumSpan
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
                dividerRect = CGRect(x: rect.minX + firstSpan, y: rect.minY, width: thickness, height: rect.height)
                secondRect = CGRect(
                    x: rect.minX + firstSpan + thickness,
                    y: rect.minY,
                    width: secondSpan,
                    height: rect.height
                )
            case .vertical:
                firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstSpan)
                dividerRect = CGRect(x: rect.minX, y: rect.minY + firstSpan, width: rect.width, height: thickness)
                secondRect = CGRect(
                    x: rect.minX,
                    y: rect.minY + firstSpan + thickness,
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
        absoluteMinimumSpan: CGFloat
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

        // Compact overflow (.proportionalShrink): proportionally compress minimums
        // while keeping a safe drag floor when possible.
        let proportion = requiredTotal > 0 ? (firstMinSpan / requiredTotal) : 0.5
        let floorRatio = min(absoluteMinimumSpan / availableSpan, 0.45)

        if floorRatio * 2 <= 0.9 {
            return (max(0.05, floorRatio), min(0.95, 1 - floorRatio))
        }

        let safeProp = min(max(proportion, 0.1), 0.9)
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
        let stripFraction: CGFloat = 0.34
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
