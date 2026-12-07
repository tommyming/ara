import CoreGraphics
import SwiftUI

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
        GeometryReader { proxy in
            let viewportSize = proxy.size
            let useFocusedPager = configuration.compactOverflowPolicy == .focusedOnly
                && !controller.isZoomed
                && viewportSize.width > 0
                && viewportSize.width < configuration.compactWidthThreshold

            if useFocusedPager {
                AraFocusedPagerView(
                    controller: controller,
                    configuration: configuration,
                    showsChrome: showsChrome,
                    paneFactory: paneFactory,
                    content: content,
                    chrome: chrome
                )
            } else {
                let layoutResult = AraLayoutEngine.layout(
                    tree: controller.tree,
                    in: viewportSize,
                    configuration: configuration,
                    zoomedPaneID: controller.zoomedPaneID
                )

                let needsScroll = configuration.compactOverflowPolicy == .scrollableCanvas
                    && !controller.isZoomed
                    && (layoutResult.canvasSize.width > viewportSize.width + 0.5
                        || layoutResult.canvasSize.height > viewportSize.height + 0.5)

                if needsScroll {
                    ScrollView([.horizontal, .vertical]) {
                        tiledCanvas(layout: layoutResult)
                    }
                } else {
                    tiledCanvas(layout: layoutResult)
                }
            }
        }
    }

    @ViewBuilder
    private func tiledCanvas(layout: LayoutResult<Pane.ID>) -> some View {
        let leaves = displayedLeaves
        let totalPaneCount = controller.paneCount
        let layoutAnimation = controller.activeDragSplitID == nil ? configuration.resizeAnimation : nil

        ZStack(alignment: .topLeading) {
            // 1. Identity-preserving flat ForEach of leaf panes
            ForEach(leaves, id: \.id) { pane in
                paneItemView(pane: pane, layout: layout, totalPaneCount: totalPaneCount)
            }

            // 2. Interactive draggable dividers overlay
            ForEach(layout.orderedDividers) { dividerLayout in
                AraDividerView(
                    layout: dividerLayout,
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
        .animation(layoutAnimation, value: controller.zoomedPaneID)
    }

    @ViewBuilder
    private func paneItemView(
        pane: Pane,
        layout: LayoutResult<Pane.ID>,
        totalPaneCount: Int
    ) -> some View {
        let frame = layout.leafFrames[pane.id]
        let isHiddenByZoom = controller.isZoomed && controller.zoomedPaneID != pane.id
        let isBeingDragged = controller.activePaneDrag?.draggedPaneID == pane.id
        let canDrag = configuration.dragAndDropEnabled && totalPaneCount > 1 && !controller.isZoomed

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
                handlePaneDragEnded(shouldCommit: shouldCommit)
            }
        )

        let renderRect = frame ?? CGRect(origin: .zero, size: layout.canvasSize)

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
        .opacity(isHiddenByZoom ? 0 : 1)
        .allowsHitTesting(!isHiddenByZoom)
        .accessibilityHidden(isHiddenByZoom)
        .zIndex(isHiddenByZoom ? 0 : (isBeingDragged ? 1 : 2))
    }

    private var displayedLeaves: [Pane] {
        let allLeaves = controller.orderedLeaves
        guard controller.isZoomed, configuration.hiddenPaneLifecycle == .detach else {
            return allLeaves
        }
        guard let zoomedID = controller.zoomedPaneID else {
            return allLeaves
        }
        return allLeaves.filter { $0.id == zoomedID }
    }

    private func handlePaneDragChanged(
        paneID: Pane.ID,
        location: CGPoint,
        layout: LayoutResult<Pane.ID>
    ) {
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

    private func handlePaneDragEnded(shouldCommit: Bool) {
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
