import CoreGraphics
import Foundation
import SwiftUI

/// Controls how the workspace adapts when nested splits exceed a compact viewport's minimum pane size budget.
public enum CompactOverflowPolicy: String, Codable, Hashable, Sendable, CaseIterable {
    /// Scales minimum pane size requirements proportionally down to `absoluteMinimumSpan`
    /// so every pane remains visible and resizable on compact iPhone screens.
    case proportionalShrink
    /// Preserves exact `minimumPaneSize` by expanding the layout canvas inside a 2D scroll view.
    case scrollableCanvas
    /// Displays the focused pane full-screen with a compact pane switcher bar when width is below
    /// `compactWidthThreshold`, while keeping the full split tree intact.
    case focusedOnly
}

/// Controls how non-zoomed panes are kept in the SwiftUI hierarchy while another pane is zoomed.
public enum HiddenPaneLifecycle: String, Codable, Hashable, Sendable, CaseIterable {
    /// Keeps non-zoomed panes mounted (hidden & non-interactive) so their `@State` and live sessions survive zoom toggles.
    case keepAlive
    /// Removes non-zoomed panes from the hierarchy while zoomed to conserve memory.
    case detach
}

/// Controls how touch drags activate on a pane's drag handle.
public enum AraPaneDragActivation: Equatable, Hashable, Sendable {
    /// Dragging immediately on the pane's drag handle lifts the pane.
    case immediateOnHandle
    /// Requires holding the drag handle for `duration` seconds before lifting the pane.
    case longPress(duration: TimeInterval = 0.22)
}

/// Controls whether split axes are restricted by device idiom and orientation.
public enum AraSplitAxisPolicy: String, Codable, Hashable, Sendable, CaseIterable {
    /// On iPhone, portrait restricts splits to `.vertical` (top/bottom) and landscape restricts
    /// splits to `.horizontal` (leading/trailing). iPadOS and macOS remain unrestricted.
    case phoneOrientationAdaptive
    /// Allows both horizontal and vertical splits on all devices and orientations.
    case unrestricted
    /// Restricts all splits and edge docks to horizontal (side-by-side).
    case horizontalOnly
    /// Restricts all splits and edge docks to vertical (top-to-bottom).
    case verticalOnly
}

/// Layout, gesture, snapping, and visual configuration for an `AraWorkspaceView`.
public struct AraConfiguration: Equatable, Sendable {
    /// Visual thickness of divider bars between panes, in points.
    public var dividerThickness: CGFloat
    /// Interactive touch hit-slop thickness along each divider, in points.
    public var dividerHitSlop: CGFloat
    /// Normalized ratios where interactive divider dragging magnetically snaps.
    public var snapRatios: [CGFloat]
    /// Distance threshold (in normalized ratio units) within which a divider snaps to a snap point.
    public var snapThreshold: CGFloat
    /// Preferred minimum size for each leaf pane.
    public var minimumPaneSize: CGSize
    /// Hard safety floor for pane spans under `.proportionalShrink` so panes remain tappable.
    public var absoluteMinimumSpan: CGFloat
    /// Behavior when the split tree's minimum size exceeds the available viewport on compact screens.
    public var compactOverflowPolicy: CompactOverflowPolicy
    /// Viewport width below which `.focusedOnly` engages automatically.
    public var compactWidthThreshold: CGFloat
    /// Lifecycle policy for sibling panes hidden during zoom/maximize.
    public var hiddenPaneLifecycle: HiddenPaneLifecycle
    /// Whether tactile haptics fire on snap points, bounds, and pane drag-and-drop transitions.
    public var hapticsEnabled: Bool
    /// Enables touch drag-and-drop docking and swapping of panes.
    public var dragAndDropEnabled: Bool
    /// How touch drags activate on pane drag handles.
    public var paneDragActivation: AraPaneDragActivation
    /// Outer fraction (0..<0.5) of a target pane that triggers edge-split docking instead of center swap.
    public var dropEdgeZoneFraction: CGFloat
    /// Outer margin (in points) along workspace bounds that triggers full-span workspace edge docking.
    public var workspaceEdgeDockInset: CGFloat
    /// Optional subtle dimming overlay opacity (`0...1`) applied to unfocused panes.
    public var unfocusedPaneDimming: CGFloat
    /// Animation applied to programmatic layout mutations (split, close, equalize, zoom, drop).
    /// Disabled automatically during active interactive divider drags.
    public var resizeAnimation: Animation?
    /// Policy governing which split axes are permitted across device idioms and orientations.
    public var splitAxisPolicy: AraSplitAxisPolicy

    public init(
        dividerThickness: CGFloat = 4,
        dividerHitSlop: CGFloat = 28,
        snapRatios: [CGFloat] = [0.25, 1.0 / 3.0, 0.5, 2.0 / 3.0, 0.75],
        snapThreshold: CGFloat = 0.025,
        minimumPaneSize: CGSize = CGSize(width: 110, height: 90),
        absoluteMinimumSpan: CGFloat = 44,
        compactOverflowPolicy: CompactOverflowPolicy = .proportionalShrink,
        compactWidthThreshold: CGFloat = 500,
        hiddenPaneLifecycle: HiddenPaneLifecycle = .keepAlive,
        hapticsEnabled: Bool = true,
        dragAndDropEnabled: Bool = true,
        paneDragActivation: AraPaneDragActivation = .immediateOnHandle,
        dropEdgeZoneFraction: CGFloat = 0.28,
        workspaceEdgeDockInset: CGFloat = 20,
        unfocusedPaneDimming: CGFloat = 0.0,
        resizeAnimation: Animation? = .spring(response: 0.26, dampingFraction: 0.86),
        splitAxisPolicy: AraSplitAxisPolicy = .phoneOrientationAdaptive
    ) {
        let clampedThickness = max(1, dividerThickness)
        self.dividerThickness = clampedThickness
        self.dividerHitSlop = max(clampedThickness, dividerHitSlop)
        self.snapRatios = snapRatios
        self.snapThreshold = max(0, snapThreshold)
        self.minimumPaneSize = CGSize(
            width: max(1, minimumPaneSize.width),
            height: max(1, minimumPaneSize.height)
        )
        self.absoluteMinimumSpan = max(1, absoluteMinimumSpan)
        self.compactOverflowPolicy = compactOverflowPolicy
        self.compactWidthThreshold = max(0, compactWidthThreshold)
        self.hiddenPaneLifecycle = hiddenPaneLifecycle
        self.hapticsEnabled = hapticsEnabled
        self.dragAndDropEnabled = dragAndDropEnabled
        self.paneDragActivation = paneDragActivation
        self.dropEdgeZoneFraction = min(max(dropEdgeZoneFraction, 0.1), 0.45)
        self.workspaceEdgeDockInset = max(0, workspaceEdgeDockInset)
        self.unfocusedPaneDimming = min(max(unfocusedPaneDimming, 0), 0.8)
        self.resizeAnimation = resizeAnimation
        self.splitAxisPolicy = splitAxisPolicy
    }

    public static let `default` = AraConfiguration()
}

private struct AraConfigurationKey: EnvironmentKey {
    static let defaultValue = AraConfiguration.default
}

extension EnvironmentValues {
    /// Configuration governing Ara workspace layout, resizing, and drag-and-drop behavior.
    public var araConfiguration: AraConfiguration {
        get { self[AraConfigurationKey.self] }
        set { self[AraConfigurationKey.self] = newValue }
    }
}

extension View {
    /// Sets the `AraConfiguration` for any `AraWorkspaceView` within this view hierarchy.
    public func araConfiguration(_ configuration: AraConfiguration) -> some View {
        environment(\.araConfiguration, configuration)
    }
}
