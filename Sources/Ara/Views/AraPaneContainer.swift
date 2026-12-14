import SwiftUI

/// Wraps an individual leaf pane with optional chrome, focus ring, dimming, drag placeholder styling,
/// and non-blocking tap-to-focus.
internal struct AraPaneContainer<
    Pane: Identifiable & Hashable & Sendable,
    Content: View,
    Chrome: View
>: View where Pane.ID: Sendable {
    let pane: Pane
    let context: AraPaneContext<Pane>
    let configuration: AraConfiguration
    let showsChrome: Bool
    let content: (Pane, AraPaneContext<Pane>) -> Content
    let chrome: (Pane, AraPaneContext<Pane>) -> Chrome

    var body: some View {
        VStack(spacing: 0) {
            if showsChrome {
                chrome(pane, context)
            }

            content(pane, context)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if !context.isFocused {
                            context.focus()
                        }
                    }
                )
        }
        .clipped()
        .overlay {
            if !context.isFocused && configuration.unfocusedPaneDimming > 0 {
                Color.black
                    .opacity(configuration.unfocusedPaneDimming)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if context.isBeingDragged {
                Rectangle()
                    .strokeBorder(
                        Color.accentColor.opacity(0.85),
                        style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                    )
                    .allowsHitTesting(false)
            } else if context.paneCount > 1 && !context.isZoomed {
                Rectangle()
                    .strokeBorder(
                        context.isFocused ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.08),
                        lineWidth: context.isFocused ? 1.5 : 0.5
                    )
                    .allowsHitTesting(false)
            }
        }
        .opacity(context.isBeingDragged ? 0.45 : 1.0)
    }
}
