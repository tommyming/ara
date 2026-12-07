import SwiftUI

/// Compact mobile focus view used when `compactOverflowPolicy == .focusedOnly`
/// on narrow screens. Preserves the underlying split tree and pane view identities while
/// letting the user focus one pane at a time and switch effortlessly via a top pill bar.
internal struct AraFocusedPagerView<
    Pane: Identifiable & Hashable & Sendable,
    Content: View,
    Chrome: View
>: View where Pane.ID: Sendable {
    let controller: AraWorkspaceController<Pane>
    let configuration: AraConfiguration
    let showsChrome: Bool
    let paneFactory: (@MainActor () -> Pane)?
    let content: (Pane, AraPaneContext<Pane>) -> Content
    let chrome: (Pane, AraPaneContext<Pane>) -> Chrome

    var body: some View {
        let leaves = controller.orderedLeaves
        let activeID = controller.focusedPaneID ?? leaves.first?.id

        VStack(spacing: 0) {
            if leaves.count > 1 {
                paneSwitcherBar(leaves: leaves, activeID: activeID)
            }

            ZStack {
                ForEach(visibleLeaves(from: leaves, activeID: activeID), id: \.id) { pane in
                    let isActive = pane.id == activeID
                    let context = AraPaneContext(
                        pane: pane,
                        isFocused: isActive,
                        isZoomed: controller.zoomedPaneID == pane.id,
                        isBeingDragged: false,
                        canDrag: false,
                        paneCount: leaves.count,
                        dragActivation: configuration.paneDragActivation,
                        focusAction: { controller.focus(pane.id) },
                        toggleZoomAction: { controller.toggleZoom(paneID: pane.id) },
                        closeAction: { _ = controller.close(paneID: pane.id) },
                        splitWithPaneAction: { direction, newPane in
                            _ = controller.split(paneID: pane.id, direction: direction, with: newPane)
                        },
                        splitWithFactoryAction: paneFactory.map { factory in
                            { @MainActor direction in
                                _ = controller.split(paneID: pane.id, direction: direction, with: factory())
                            }
                        },
                        onDragChanged: { _ in },
                        onDragEnded: { _ in }
                    )

                    AraPaneContainer(
                        pane: pane,
                        context: context,
                        configuration: configuration,
                        showsChrome: showsChrome,
                        content: content,
                        chrome: chrome
                    )
                    .opacity(isActive ? 1 : 0)
                    .allowsHitTesting(isActive)
                    .accessibilityHidden(!isActive)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func visibleLeaves(from leaves: [Pane], activeID: Pane.ID?) -> [Pane] {
        switch configuration.hiddenPaneLifecycle {
        case .keepAlive:
            return leaves
        case .detach:
            guard let activeID else { return [] }
            return leaves.filter { $0.id == activeID }
        }
    }

    private func paneSwitcherBar(leaves: [Pane], activeID: Pane.ID?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(leaves.enumerated()), id: \.element.id) { index, pane in
                    let isSelected = pane.id == activeID
                    Button {
                        withAnimation(configuration.resizeAnimation) {
                            controller.focus(pane.id)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("\(index + 1)")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                            Text(araDisplayTitle(for: pane))
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(Color.primary.opacity(0.03))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
        }
    }
}
