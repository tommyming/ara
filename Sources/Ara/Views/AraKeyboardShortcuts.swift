import SwiftUI

private struct AraKeyboardShortcutsModifier<Pane: Identifiable & Hashable & Sendable>: ViewModifier where Pane.ID: Sendable {
    @Environment(\.araConfiguration) private var configuration
    let controller: AraWorkspaceController<Pane>
    let paneFactory: (@MainActor () -> Pane)?

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    if let paneFactory {
                        Button("") {
                            withAnimation(configuration.resizeAnimation) {
                                _ = controller.splitFocused(.trailing, with: paneFactory())
                            }
                        }
                        .keyboardShortcut("d", modifiers: .command)

                        Button("") {
                            withAnimation(configuration.resizeAnimation) {
                                _ = controller.splitFocused(.bottom, with: paneFactory())
                            }
                        }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                    }

                    Button("") {
                        withAnimation(configuration.resizeAnimation) {
                            _ = controller.closeFocused()
                        }
                    }
                    .keyboardShortcut("w", modifiers: .command)

                    Button("") {
                        withAnimation(configuration.resizeAnimation) {
                            controller.toggleZoom()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])

                    Button("") {
                        withAnimation(configuration.resizeAnimation) {
                            controller.equalize()
                        }
                    }
                    .keyboardShortcut("e", modifiers: .command)

                    Button("") {
                        withAnimation(configuration.resizeAnimation) {
                            _ = controller.undo()
                        }
                    }
                    .keyboardShortcut("z", modifiers: .command)

                    Button("") {
                        withAnimation(configuration.resizeAnimation) {
                            _ = controller.redo()
                        }
                    }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                }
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
    /// - `⌘W`: Close focused pane
    /// - `⇧⌘↩`: Toggle zoom on focused pane
    /// - `⌘E`: Equalize splits
    /// - `⌘Z` / `⇧⌘Z`: Undo / Redo
    public func araKeyboardShortcuts<Pane: Identifiable & Hashable & Sendable>(
        controller: AraWorkspaceController<Pane>,
        paneFactory: (@MainActor () -> Pane)? = nil
    ) -> some View where Pane.ID: Sendable {
        modifier(AraKeyboardShortcutsModifier(controller: controller, paneFactory: paneFactory))
    }
}
