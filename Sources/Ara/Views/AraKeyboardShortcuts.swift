import SwiftUI

internal struct AraKeyboardShortcutAvailability: Equatable, Sendable {
    let canSplitHorizontal: Bool
    let canSplitVertical: Bool
    let canClose: Bool
    let canToggleZoom: Bool
    let canEqualize: Bool
    let canUndo: Bool
    let canRedo: Bool

    @MainActor
    init<Pane: Identifiable & Hashable & Sendable>(
        controller: AraWorkspaceController<Pane>,
        allowClosingLastPane: Bool = false
    ) where Pane.ID: Sendable {
        self.canSplitHorizontal = controller.allowedSplitAxes.allows(.horizontal)
        self.canSplitVertical = controller.allowedSplitAxes.allows(.vertical)
        self.canClose = allowClosingLastPane ? controller.paneCount > 0 : controller.paneCount > 1
        self.canToggleZoom = controller.paneCount > 1 || controller.isZoomed
        self.canEqualize = controller.paneCount > 1
        self.canUndo = controller.canUndo
        self.canRedo = controller.canRedo
    }
}

private struct AraKeyboardShortcutsModifier<Pane: Identifiable & Hashable & Sendable>: ViewModifier where Pane.ID: Sendable {
    @Environment(\.araConfiguration) private var configuration
    let controller: AraWorkspaceController<Pane>
    let paneFactory: (@MainActor () -> Pane)?
    let allowClosingLastPane: Bool

    func body(content: Content) -> some View {
        let availability = AraKeyboardShortcutAvailability(
            controller: controller,
            allowClosingLastPane: allowClosingLastPane
        )

        content
            .background {
                ZStack {
                    if let paneFactory {
                        Button("Split Right") {
                            guard availability.canSplitHorizontal else { return }
                            withAnimation(configuration.resizeAnimation) {
                                _ = controller.splitFocused(.trailing, with: paneFactory())
                            }
                        }
                        .keyboardShortcut("d", modifiers: .command)
                        .disabled(!availability.canSplitHorizontal)

                        Button("Split Down") {
                            guard availability.canSplitVertical else { return }
                            withAnimation(configuration.resizeAnimation) {
                                _ = controller.splitFocused(.bottom, with: paneFactory())
                            }
                        }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                        .disabled(!availability.canSplitVertical)
                    }

                    Button("Close Pane") {
                        guard availability.canClose else { return }
                        withAnimation(configuration.resizeAnimation) {
                            _ = controller.closeFocused()
                        }
                    }
                    .keyboardShortcut("w", modifiers: .command)
                    .disabled(!availability.canClose)

                    Button("Toggle Zoom") {
                        withAnimation(configuration.resizeAnimation) {
                            controller.toggleZoom()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(!availability.canToggleZoom)

                    Button("Equalize Splits") {
                        withAnimation(configuration.resizeAnimation) {
                            controller.equalize()
                        }
                    }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(!availability.canEqualize)

                    Button("Undo Layout") {
                        withAnimation(configuration.resizeAnimation) {
                            _ = controller.undo()
                        }
                    }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!availability.canUndo)

                    Button("Redo Layout") {
                        withAnimation(configuration.resizeAnimation) {
                            _ = controller.redo()
                        }
                    }
                    .keyboardShortcut("z", modifiers: [.command, .option, .shift])
                    .disabled(!availability.canRedo)
                }
                .frame(width: 0, height: 0)
                .clipped()
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

extension View {
    /// Attaches standard split-pane hardware keyboard shortcuts for iPadOS and macOS:
    /// - `⌘D`: Split trailing (right)
    /// - `⇧⌘D`: Split bottom (down)
    /// - `⌘W`: Close focused pane (preserves the last pane unless `allowClosingLastPane` is `true`)
    /// - `⇧⌘↩`: Toggle zoom on focused pane
    /// - `⌘E`: Equalize splits
    /// - `⌥⌘Z` / `⇧⌥⌘Z`: Undo / Redo layout (keeps `⌘Z` / `⇧⌘Z` free for text editing)
    public func araKeyboardShortcuts<Pane: Identifiable & Hashable & Sendable>(
        controller: AraWorkspaceController<Pane>,
        paneFactory: (@MainActor () -> Pane)? = nil,
        allowClosingLastPane: Bool = false
    ) -> some View where Pane.ID: Sendable {
        modifier(
            AraKeyboardShortcutsModifier(
                controller: controller,
                paneFactory: paneFactory,
                allowClosingLastPane: allowClosingLastPane
            )
        )
    }
}
