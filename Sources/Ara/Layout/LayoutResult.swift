import CoreGraphics
import Foundation

/// Computed geometry and drag bounds for a single split divider.
public struct DividerLayout: Identifiable, Equatable, Sendable {
    public let splitID: SplitID
    public let frame: CGRect
    public let containerRect: CGRect
    public let axis: SplitAxis
    /// Effective rendered ratio (after clamping to `minRatio...maxRatio`).
    public let ratio: CGFloat
    public let minRatio: CGFloat
    public let maxRatio: CGFloat

    public var id: SplitID { splitID }

    public init(
        splitID: SplitID,
        frame: CGRect,
        containerRect: CGRect,
        axis: SplitAxis,
        ratio: CGFloat,
        minRatio: CGFloat,
        maxRatio: CGFloat
    ) {
        self.splitID = splitID
        self.frame = frame
        self.containerRect = containerRect
        self.axis = axis
        self.ratio = ratio
        self.minRatio = minRatio
        self.maxRatio = maxRatio
    }
}

/// Complete deterministic layout solution produced by `AraLayoutEngine`.
public struct LayoutResult<PaneID: Hashable & Sendable>: Equatable, Sendable {
    /// Final layout canvas size (equals viewport size unless `.scrollableCanvas` expands beyond it).
    public let canvasSize: CGSize
    /// Computed frame for every visible leaf pane in canvas coordinates.
    public let leafFrames: [PaneID: CGRect]
    /// Computed geometry for every active split divider, keyed by `SplitID`.
    public let dividerLayouts: [SplitID: DividerLayout]
    /// Active dividers in deterministic pre-order for stable `ForEach` rendering.
    public let orderedDividers: [DividerLayout]
    /// Minimum size required to satisfy `configuration.minimumPaneSize` across all nested splits.
    public let requiredMinimumSize: CGSize

    public init(
        canvasSize: CGSize,
        leafFrames: [PaneID: CGRect],
        dividerLayouts: [SplitID: DividerLayout],
        orderedDividers: [DividerLayout],
        requiredMinimumSize: CGSize
    ) {
        self.canvasSize = canvasSize
        self.leafFrames = leafFrames
        self.dividerLayouts = dividerLayouts
        self.orderedDividers = orderedDividers
        self.requiredMinimumSize = requiredMinimumSize
    }

    public static var empty: LayoutResult<PaneID> {
        LayoutResult(
            canvasSize: .zero,
            leafFrames: [:],
            dividerLayouts: [:],
            orderedDividers: [],
            requiredMinimumSize: .zero
        )
    }
}
