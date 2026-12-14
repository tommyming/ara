import SwiftUI

/// Horizontal pill switcher bar shown above the workspace when `compactOverflowPolicy == .focusedOnly`
/// engages on narrow screens.
internal struct AraFocusedPaneSwitcherBar<Pane: Identifiable & Hashable & Sendable>: View where Pane.ID: Sendable {
    let leaves: [Pane]
    let activeID: Pane.ID?
    let resizeAnimation: Animation?
    let onSelect: (Pane.ID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(leaves.enumerated()), id: \.element.id) { index, pane in
                    let isSelected = pane.id == activeID
                    Button {
                        withAnimation(resizeAnimation) {
                            onSelect(pane.id)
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
