import CoreGraphics
import SwiftUI

/// Non-interactive overlay rendering the animated drop-zone highlight and floating drag pill
/// while the user drags a pane across the workspace.
internal struct AraDropOverlayView<Pane: Identifiable & Hashable & Sendable>: View where Pane.ID: Sendable {
    let session: AraPaneDragSession<Pane.ID>
    let draggedPane: Pane?
    let canvasSize: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let target = session.hoveredTarget, let rect = session.previewRect {
                dropPreview(for: target, rect: rect)
                    .transition(.opacity)
            }

            floatingDragCard
                .position(clampedCardPosition)
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.22, dampingFraction: 0.84), value: session.hoveredTarget)
        .animation(.spring(response: 0.22, dampingFraction: 0.84), value: session.previewRect)
    }

    private func dropPreview(for target: AraDropTarget<Pane.ID>, rect: CGRect) -> some View {
        let insetRect = rect.insetBy(dx: 4, dy: 4)
        let displayRect = (insetRect.width > 8 && insetRect.height > 8) ? insetRect : rect

        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(0.20))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }

            HStack(spacing: 6) {
                Image(systemName: targetIcon(for: target))
                    .font(.system(size: 13, weight: .semibold))
                Text(targetLabel(for: target))
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.accentColor.opacity(0.92))
            )
            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        }
        .frame(width: max(displayRect.width, 1), height: max(displayRect.height, 1))
        .offset(x: displayRect.minX, y: displayRect.minY)
    }

    private var floatingDragCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(draggedPane.map { araDisplayTitle(for: $0) } ?? "Moving Pane")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.75), lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }

    private var clampedCardPosition: CGPoint {
        // Offset upward slightly so a thumb on iPhone does not cover the drop target or badge.
        let desiredY = session.currentLocation.y - 40
        let x = min(max(session.currentLocation.x, 60), max(canvasSize.width - 60, 60))
        let y = min(max(desiredY, 24), max(canvasSize.height - 24, 24))
        return CGPoint(x: x, y: y)
    }

    private func targetIcon(for target: AraDropTarget<Pane.ID>) -> String {
        switch target {
        case .swap:
            return "arrow.left.arrow.right"
        case .split(_, let direction), .workspaceEdge(let direction):
            switch direction {
            case .leading: return "rectangle.lefthalf.inset.filled"
            case .trailing: return "rectangle.righthalf.inset.filled"
            case .top: return "rectangle.tophalf.inset.filled"
            case .bottom: return "rectangle.bottomhalf.inset.filled"
            }
        }
    }

    private func targetLabel(for target: AraDropTarget<Pane.ID>) -> String {
        switch target {
        case .swap:
            return "Swap"
        case .split(_, let direction):
            switch direction {
            case .leading: return "Dock Left"
            case .trailing: return "Dock Right"
            case .top: return "Dock Top"
            case .bottom: return "Dock Bottom"
            }
        case .workspaceEdge(let direction):
            switch direction {
            case .leading: return "Edge Left"
            case .trailing: return "Edge Right"
            case .top: return "Edge Top"
            case .bottom: return "Edge Bottom"
            }
        }
    }
}
