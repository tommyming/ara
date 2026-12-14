import CoreGraphics
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Primary SwiftUI split-pane workspace container for iOS, iPadOS, and macOS.
///
/// Renders all panes in a flat `ForEach` keyed by `Pane.ID` using frames computed by
/// `AraLayoutEngine`, guaranteeing that splitting, closing siblings, dragging/re-docking,
/// or zooming never destroys existing pane `@State` or `UIViewRepresentable` sessions.
public struct AraWorkspaceView<
    Pane: Identifiable & Hashable & Sendable,
    Content: View,
    Chrome: View,
    DividerContent: View
>: View where Pane.ID: Sendable {
    @Environment(\.araConfiguration) private var configuration
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private let controller: AraWorkspaceController<Pane>
    private let showsChrome: Bool
    private let paneFactory: (@MainActor () -> Pane)?
    private let content: (Pane, AraPaneContext<Pane>) -> Content
    private let chrome: (Pane, AraPaneContext<Pane>) -> Chrome
    private let divider: (AraDividerState) -> DividerContent

    /// Creates a fully customizable workspace view with custom pane chrome and custom dividers.
    public init(
        controller: AraWorkspaceController<Pane>,
        showsChrome: Bool = true,
        paneFactory: (@MainActor () -> Pane)? = nil,
        @ViewBuilder content: @escaping (Pane, AraPaneContext<Pane>) -> Content,
        @ViewBuilder chrome: @escaping (Pane, AraPaneContext<Pane>) -> Chrome,
        @ViewBuilder divider: @escaping (AraDividerState) -> DividerContent
    ) {
        self.controller = controller
        self.showsChrome = showsChrome
        self.paneFactory = paneFactory
        self.content = content
        self.chrome = chrome
        self.divider = divider
    }

    public var body: some View {
        GeometryReader { outerProxy in
            let resolvedAxes = resolvedAllowedSplitAxes(for: outerProxy.size)
            let activeTree = resolvedAxes.restrictedAxis.map { controller.tree.reoriented(to: $0) } ?? controller.tree
            let leaves = activeTree.leaves
            let useFocusedPager = configuration.compactOverflowPolicy == .focusedOnly
                && !controller.isZoomed
                && outerProxy.size.width > 0
                && outerProxy.size.width < configuration.compactWidthThreshold
            let singlePaneID = controller.zoomedPaneID
                ?? (useFocusedPager ? (controller.focusedPaneID ?? leaves.first?.id) : nil)

            VStack(spacing: 0) {
                if useFocusedPager, leaves.count > 1 {
                    AraFocusedPaneSwitcherBar(
                        leaves: leaves,
                        activeID: singlePaneID,
                        resizeAnimation: configuration.resizeAnimation,
                        onSelect: { paneID in
                            controller.focus(paneID)
                        }
                    )
                }

                GeometryReader { canvasProxy in
                    let viewportSize = canvasProxy.size
                    let layoutResult = AraLayoutEngine.layout(
                        tree: activeTree,
                        in: viewportSize,
                        configuration: configuration,
                        zoomedPaneID: singlePaneID
                    )
                    let preserveTiledFramesForHidden = controller.isZoomed
                        && !useFocusedPager
                        && configuration.hiddenPaneLifecycle == .keepAlive
                        && leaves.count > 1
                    let hiddenFallbackFrames: [Pane.ID: CGRect] = preserveTiledFramesForHidden
                        ? AraLayoutEngine.layout(
                            tree: activeTree,
                            in: viewportSize,
                            configuration: configuration,
                            zoomedPaneID: nil
                        ).leafFrames
                        : [:]
                    let needsScroll = configuration.compactOverflowPolicy == .scrollableCanvas
                        && singlePaneID == nil
                        && (layoutResult.canvasSize.width > viewportSize.width + 0.5
                            || layoutResult.canvasSize.height > viewportSize.height + 0.5)

                    // Keep a single ScrollView + tiledCanvas hierarchy so policy or zoom transitions preserve pane @State.
                    ScrollView([.horizontal, .vertical]) {
                        tiledCanvas(
                            layout: layoutResult,
                            leaves: leaves,
                            allowedSplitAxes: resolvedAxes,
                            singlePaneID: singlePaneID,
                            hiddenFallbackFrames: hiddenFallbackFrames
                        )
                    }
                    .scrollDisabled(!needsScroll)
                    .scrollIndicators(needsScroll ? .automatic : .hidden)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear {
                controller.setAllowedSplitAxes(resolvedAxes)
            }
            .onChange(of: resolvedAxes) { _, newAxes in
                withAnimation(configuration.resizeAnimation) {
                    controller.setAllowedSplitAxes(newAxes)
                }
            }
        }
    }

    private func resolvedAllowedSplitAxes(for viewportSize: CGSize) -> AraAllowedSplitAxes {
        #if os(iOS)
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let isLandscape: Bool = switch verticalSizeClass {
        case .compact:
            true
        case .regular:
            false
        default:
            viewportSize.width > viewportSize.height
        }
        #else
        let isPhone = false
        let isLandscape = viewportSize.width > viewportSize.height
        #endif
        return AraLayoutEngine.resolveAllowedSplitAxes(
            policy: configuration.splitAxisPolicy,
            isPhone: isPhone,
            isLandscape: isLandscape
        )
    }

    @ViewBuilder
    private func tiledCanvas(
        layout: LayoutResult<Pane.ID>,
        leaves allLeaves: [Pane],
        allowedSplitAxes: AraAllowedSplitAxes,
        singlePaneID: Pane.ID?,
        hiddenFallbackFrames: [Pane.ID: CGRect]
    ) -> some View {
        let leaves = displayedLeaves(from: allLeaves, singlePaneID: singlePaneID)
        let totalPaneCount = allLeaves.count
        let layoutAnimation = controller.activeDragSplitID == nil ? configuration.resizeAnimation : nil

        ZStack(alignment: .topLeading) {
            // 1. Identity-preserving flat ForEach of leaf panes
            ForEach(leaves, id: \.id) { pane in
                paneItemView(
                    pane: pane,
                    layout: layout,
                    totalPaneCount: totalPaneCount,
                    allowedSplitAxes: allowedSplitAxes,
                    singlePaneID: singlePaneID,
                    hiddenFallbackFrames: hiddenFallbackFrames
                )
            }

            // 2. Interactive draggable dividers overlay
            ForEach(layout.orderedDividers) { dividerLayout in
                let hitGeometry = AraLayoutEngine.dividerHitGeometry(
                    for: dividerLayout,
                    in: layout,
                    configuration: configuration,
                    showsChrome: showsChrome
                )
                AraDividerView(
                    layout: dividerLayout,
                    hitGeometry: hitGeometry,
                    configuration: configuration,
                    isDraggingExternally: controller.activeDragSplitID == dividerLayout.splitID,
                    onBeginDrag: {
                        controller.beginInteractiveResize(splitID: dividerLayout.splitID)
                    },
                    onUpdateRatio: { newRatio in
                        controller.updateInteractiveResize(splitID: dividerLayout.splitID, ratio: newRatio)
                    },
                    onEndDrag: {
                        controller.endInteractiveResize(splitID: dividerLayout.splitID)
                    },
                    onDoubleTapReset: {
                        withAnimation(configuration.resizeAnimation) {
                            controller.resetSplitRatio(splitID: dividerLayout.splitID, to: 0.5)
                        }
                    },
                    dividerContent: divider
                )
                .zIndex(10)
            }

            // 3. Touch drag-and-drop preview & floating card overlay
            if let dragSession = controller.activePaneDrag {
                AraDropOverlayView(
                    session: dragSession,
                    draggedPane: controller.tree.pane(withID: dragSession.draggedPaneID),
                    canvasSize: layout.canvasSize
                )
                .zIndex(20)
            }
        }
        .frame(width: layout.canvasSize.width, height: layout.canvasSize.height, alignment: .topLeading)
        .coordinateSpace(name: AraCoordinateSpace.workspace)
        .animation(layoutAnimation, value: controller.tree)
        .animation(layoutAnimation, value: singlePaneID)
    }

    @ViewBuilder
    private func paneItemView(
        pane: Pane,
        layout: LayoutResult<Pane.ID>,
        totalPaneCount: Int,
        allowedSplitAxes: AraAllowedSplitAxes,
        singlePaneID: Pane.ID?,
        hiddenFallbackFrames: [Pane.ID: CGRect]
    ) -> some View {
        let isHiddenBySinglePane = singlePaneID != nil && singlePaneID != pane.id
        let isBeingDragged = controller.activePaneDrag?.draggedPaneID == pane.id
        let canDrag = configuration.dragAndDropEnabled && totalPaneCount > 1 && singlePaneID == nil

        let factoryClosure: (@MainActor (SplitDirection) -> Void)? = paneFactory.map { factory in
            { @MainActor direction in
                withAnimation(configuration.resizeAnimation) {
                    _ = controller.split(paneID: pane.id, direction: direction, with: factory())
                }
            }
        }

        let paneContext = AraPaneContext(
            pane: pane,
            isFocused: controller.focusedPaneID == pane.id,
            isZoomed: controller.zoomedPaneID == pane.id,
            isBeingDragged: isBeingDragged,
            canDrag: canDrag,
            paneCount: totalPaneCount,
            allowedSplitAxes: allowedSplitAxes,
            dragActivation: configuration.paneDragActivation,
            focusAction: {
                controller.focus(pane.id)
            },
            toggleZoomAction: {
                withAnimation(configuration.resizeAnimation) {
                    controller.toggleZoom(paneID: pane.id)
                }
            },
            closeAction: {
                withAnimation(configuration.resizeAnimation) {
                    _ = controller.close(paneID: pane.id, layoutHint: layout)
                }
            },
            splitWithPaneAction: { direction, newPane in
                withAnimation(configuration.resizeAnimation) {
                    _ = controller.split(paneID: pane.id, direction: direction, with: newPane)
                }
            },
            splitWithFactoryAction: factoryClosure,
            onDragChanged: { location in
                handlePaneDragChanged(paneID: pane.id, location: location, layout: layout)
            },
            onDragEnded: { shouldCommit in
                handlePaneDragEnded(paneID: pane.id, shouldCommit: shouldCommit)
            }
        )

        let renderRect = AraLayoutEngine.paneRenderRect(
            for: pane.id,
            in: layout,
            hiddenFallbackFrames: hiddenFallbackFrames
        )

        AraPaneContainer(
            pane: pane,
            context: paneContext,
            configuration: configuration,
            showsChrome: showsChrome,
            content: content,
            chrome: chrome
        )
        .frame(width: max(renderRect.width, 0), height: max(renderRect.height, 0))
        .offset(x: renderRect.minX, y: renderRect.minY)
        .opacity(isHiddenBySinglePane ? 0 : 1)
        .allowsHitTesting(!isHiddenBySinglePane)
        .accessibilityHidden(isHiddenBySinglePane)
        .zIndex(isHiddenBySinglePane ? 0 : (isBeingDragged ? 1 : 2))
    }

    private func displayedLeaves(from allLeaves: [Pane], singlePaneID: Pane.ID?) -> [Pane] {
        guard let singlePaneID, configuration.hiddenPaneLifecycle == .detach else {
            return allLeaves
        }
        return allLeaves.filter { $0.id == singlePaneID }
    }

    private func handlePaneDragChanged(
        paneID: Pane.ID,
        location: CGPoint,
        layout: LayoutResult<Pane.ID>
    ) {
        if let existing = controller.activePaneDrag, existing.draggedPaneID != paneID {
            return
        }
        if controller.activePaneDrag == nil {
            if controller.beginPaneDrag(paneID: paneID, at: location) {
                AraHaptics.trigger(.dragStart, enabled: configuration.hapticsEnabled)
            }
        }

        let targetChanged = controller.updatePaneDrag(
            location: location,
            in: layout,
            configuration: configuration
        )
        if targetChanged {
            AraHaptics.trigger(.dropTargetChanged, enabled: configuration.hapticsEnabled)
        }
    }

    private func handlePaneDragEnded(paneID: Pane.ID, shouldCommit: Bool) {
        guard controller.activePaneDrag?.draggedPaneID == paneID else { return }
        if shouldCommit {
            let committed = withAnimation(configuration.resizeAnimation) {
                controller.endPaneDrag()
            }
            if committed {
                AraHaptics.trigger(.dropCommit, enabled: configuration.hapticsEnabled)
            }
        } else {
            controller.cancelPaneDrag()
        }
    }
}

// MARK: - Ergonomic Convenience Initializers

extension AraWorkspaceView where Chrome == AraDefaultPaneChrome<Pane>, DividerContent == AraDefaultDividerView {
    /// Creates a workspace view using the built-in pane chrome and draggable dividers.
    public init(
        controller: AraWorkspaceController<Pane>,
        showsChrome: Bool = true,
        paneFactory: (@MainActor () -> Pane)? = nil,
        @ViewBuilder content: @escaping (Pane, AraPaneContext<Pane>) -> Content
    ) {
        self.init(
            controller: controller,
            showsChrome: showsChrome,
            paneFactory: paneFactory,
            content: content,
            chrome: { pane, context in
                AraDefaultPaneChrome(pane: pane, context: context)
            },
            divider: { state in
                AraDefaultDividerView(state: state)
            }
        )
    }
}

extension AraWorkspaceView where DividerContent == AraDefaultDividerView {
    /// Creates a workspace view with custom pane chrome and the built-in draggable dividers.
    public init(
        controller: AraWorkspaceController<Pane>,
        paneFactory: (@MainActor () -> Pane)? = nil,
        @ViewBuilder content: @escaping (Pane, AraPaneContext<Pane>) -> Content,
        @ViewBuilder chrome: @escaping (Pane, AraPaneContext<Pane>) -> Chrome
    ) {
        self.init(
            controller: controller,
            showsChrome: true,
            paneFactory: paneFactory,
            content: content,
            chrome: chrome,
            divider: { state in
                AraDefaultDividerView(state: state)
            }
        )
    }
}

extension AraWorkspaceView where Chrome == AraDefaultPaneChrome<Pane> {
    /// Creates a workspace view with the built-in pane chrome and a custom divider renderer.
    public init(
        controller: AraWorkspaceController<Pane>,
        showsChrome: Bool = true,
        paneFactory: (@MainActor () -> Pane)? = nil,
        @ViewBuilder content: @escaping (Pane, AraPaneContext<Pane>) -> Content,
        @ViewBuilder divider: @escaping (AraDividerState) -> DividerContent
    ) {
        self.init(
            controller: controller,
            showsChrome: showsChrome,
            paneFactory: paneFactory,
            content: content,
            chrome: { pane, context in
                AraDefaultPaneChrome(pane: pane, context: context)
            },
            divider: divider
        )
    }
}
