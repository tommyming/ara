import CoreGraphics
import SwiftUI

/// Context passed to pane content and custom chrome builders, exposing live state and actions.
@MainActor
public struct AraPaneContext<Pane: Identifiable & Hashable & Sendable> where Pane.ID: Sendable {
    public let pane: Pane
    public let isFocused: Bool
    public let isZoomed: Bool
    public let isBeingDragged: Bool
    public let canDrag: Bool
    public let paneCount: Int
    public let hasPaneFactory: Bool
    internal let dragActivation: AraPaneDragActivation

    private let focusAction: @MainActor () -> Void
    private let toggleZoomAction: @MainActor () -> Void
    private let closeAction: @MainActor () -> Void
    private let splitWithPaneAction: @MainActor (SplitDirection, Pane) -> Void
    private let splitWithFactoryAction: (@MainActor (SplitDirection) -> Void)?
    internal let onDragChanged: @MainActor (CGPoint) -> Void
    internal let onDragEnded: @MainActor (Bool) -> Void

    internal init(
        pane: Pane,
        isFocused: Bool,
        isZoomed: Bool,
        isBeingDragged: Bool,
        canDrag: Bool,
        paneCount: Int,
        dragActivation: AraPaneDragActivation,
        focusAction: @escaping @MainActor () -> Void,
        toggleZoomAction: @escaping @MainActor () -> Void,
        closeAction: @escaping @MainActor () -> Void,
        splitWithPaneAction: @escaping @MainActor (SplitDirection, Pane) -> Void,
        splitWithFactoryAction: (@MainActor (SplitDirection) -> Void)?,
        onDragChanged: @escaping @MainActor (CGPoint) -> Void,
        onDragEnded: @escaping @MainActor (Bool) -> Void
    ) {
        self.pane = pane
        self.isFocused = isFocused
        self.isZoomed = isZoomed
        self.isBeingDragged = isBeingDragged
        self.canDrag = canDrag
        self.paneCount = paneCount
        self.hasPaneFactory = splitWithFactoryAction != nil
        self.dragActivation = dragActivation
        self.focusAction = focusAction
        self.toggleZoomAction = toggleZoomAction
        self.closeAction = closeAction
        self.splitWithPaneAction = splitWithPaneAction
        self.splitWithFactoryAction = splitWithFactoryAction
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    /// Focuses this pane.
    public func focus() {
        focusAction()
    }

    /// Toggles zoom/maximize for this pane.
    public func toggleZoom() {
        toggleZoomAction()
    }

    /// Closes this pane.
    public func close() {
        closeAction()
    }

    /// Splits this pane along `direction` with an explicit `newPane`.
    public func split(_ direction: SplitDirection, with newPane: Pane) {
        splitWithPaneAction(direction, newPane)
    }

    /// Splits this pane along `direction` using the workspace's configured pane factory.
    public func split(_ direction: SplitDirection) {
        splitWithFactoryAction?(direction)
    }
}

// MARK: - Touch Drag Handle Modifier

private struct AraPaneDragHandleModifier<Pane: Identifiable & Hashable & Sendable>: ViewModifier where Pane.ID: Sendable {
    let context: AraPaneContext<Pane>
    @State private var isDraggingLocally = false

    func body(content: Content) -> some View {
        if context.canDrag {
            switch context.dragActivation {
            case .immediateOnHandle:
                content
                    .contentShape(Rectangle())
                    .highPriorityGesture(immediateDragGesture)
            case .longPress(let duration):
                content
                    .contentShape(Rectangle())
                    .highPriorityGesture(longPressDragGesture(duration: duration))
            }
        } else {
            content
        }
    }

    private var immediateDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(AraCoordinateSpace.workspace))
            .onChanged { value in
                isDraggingLocally = true
                context.onDragChanged(value.location)
            }
            .onEnded { value in
                if isDraggingLocally {
                    context.onDragChanged(value.location)
                    context.onDragEnded(true)
                    isDraggingLocally = false
                }
            }
    }

    private func longPressDragGesture(duration: TimeInterval) -> some Gesture {
        LongPressGesture(minimumDuration: duration)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(AraCoordinateSpace.workspace)))
            .onChanged { value in
                switch value {
                case .first(true):
                    break
                case .second(true, let drag?):
                    isDraggingLocally = true
                    context.onDragChanged(drag.location)
                default:
                    break
                }
            }
            .onEnded { value in
                switch value {
                case .second(true, let drag?):
                    context.onDragChanged(drag.location)
                    context.onDragEnded(true)
                default:
                    if isDraggingLocally {
                        context.onDragEnded(false)
                    }
                }
                isDraggingLocally = false
            }
    }
}

extension View {
    /// Turns any view (such as a custom pane header or grabber pill) into a touch-first drag handle
    /// that lifts and re-docks or swaps the pane within the `AraWorkspaceView`.
    public func araPaneDragHandle<Pane: Identifiable & Hashable & Sendable>(
        _ context: AraPaneContext<Pane>
    ) -> some View where Pane.ID: Sendable {
        modifier(AraPaneDragHandleModifier(context: context))
    }
}

// MARK: - Default Pane Chrome

/// Compact pane header bar with integrated touch drag handle, focus indicator,
/// split buttons, zoom/restore toggle, and close button.
public struct AraDefaultPaneChrome<Pane: Identifiable & Hashable & Sendable>: View where Pane.ID: Sendable {
    public let pane: Pane
    public let context: AraPaneContext<Pane>

    public init(pane: Pane, context: AraPaneContext<Pane>) {
        self.pane = pane
        self.context = context
    }

    public var body: some View {
        HStack(spacing: 6) {
            // Drag handle + focus badge + title
            HStack(spacing: 6) {
                if context.canDrag {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(context.isFocused ? Color.accentColor : Color.secondary.opacity(0.7))
                } else {
                    Circle()
                        .fill(context.isFocused ? Color.accentColor : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                }

                Text(araDisplayTitle(for: pane))
                    .font(.caption.weight(context.isFocused ? .semibold : .medium))
                    .foregroundStyle(context.isFocused ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .araPaneDragHandle(context)

            // Compact pane action buttons
            HStack(spacing: 2) {
                if context.hasPaneFactory {
                    chromeButton(
                        systemImage: "rectangle.split.2x1",
                        accessibilityLabel: "Split Right"
                    ) {
                        context.split(.trailing)
                    }

                    chromeButton(
                        systemImage: "rectangle.split.1x2",
                        accessibilityLabel: "Split Down"
                    ) {
                        context.split(.bottom)
                    }
                }

                if context.paneCount > 1 || context.isZoomed {
                    chromeButton(
                        systemImage: context.isZoomed
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        accessibilityLabel: context.isZoomed ? "Restore Pane" : "Zoom Pane"
                    ) {
                        context.toggleZoom()
                    }
                }

                if context.paneCount > 1 {
                    chromeButton(
                        systemImage: "xmark",
                        accessibilityLabel: "Close Pane"
                    ) {
                        context.close()
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(headerBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
        }
    }

    private var headerBackground: some View {
        Group {
            if context.isFocused {
                Color.accentColor.opacity(0.10)
            } else {
                Color.primary.opacity(0.04)
            }
        }
    }

    private func chromeButton(
        systemImage: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(context.isFocused ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
