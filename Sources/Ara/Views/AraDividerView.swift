import CoreGraphics
import SwiftUI

/// Visual state provided to custom divider views.
public struct AraDividerState: Equatable, Sendable {
    public let axis: SplitAxis
    public let isDragging: Bool
    public let isHovering: Bool
    public let snappedRatio: CGFloat?
    public let ratio: CGFloat
    public let minRatio: CGFloat
    public let maxRatio: CGFloat
}

/// Default hairline divider with an interactive centered grabber pill.
public struct AraDefaultDividerView: View {
    public let state: AraDividerState

    public init(state: AraDividerState) {
        self.state = state
    }

    public var body: some View {
        ZStack {
            Rectangle()
                .fill(lineColor)

            Capsule()
                .fill(pillColor)
                .frame(
                    width: state.axis == .horizontal ? pillThickness : pillLength,
                    height: state.axis == .horizontal ? pillLength : pillThickness
                )
        }
        .animation(.easeOut(duration: 0.14), value: state.isDragging)
        .animation(.easeOut(duration: 0.14), value: state.isHovering)
    }

    private var lineColor: Color {
        if state.isDragging {
            return Color.accentColor.opacity(0.85)
        } else if state.isHovering {
            return Color.accentColor.opacity(0.45)
        } else {
            return Color.primary.opacity(0.14)
        }
    }

    private var pillColor: Color {
        if state.isDragging {
            return Color.accentColor
        } else if state.isHovering {
            return Color.accentColor.opacity(0.8)
        } else {
            return Color.secondary.opacity(0.55)
        }
    }

    private var pillThickness: CGFloat {
        state.isDragging ? 4.5 : (state.isHovering ? 3.5 : 2.5)
    }

    private var pillLength: CGFloat {
        state.isDragging ? 38 : (state.isHovering ? 32 : 24)
    }
}

/// Hit-test shape that narrows a vertical divider's hit area around adjacent pane chrome bars.
internal struct DividerHitShape: Shape {
    let geometry: DividerHitGeometry

    func path(in rect: CGRect) -> Path {
        guard !geometry.narrowBands.isEmpty else {
            return Path(rect)
        }

        let narrowWidth = min(rect.width, geometry.visualFrame.width + 4)
        let visualMidX = geometry.visualFrame.midX - geometry.hitFrame.minX
        let narrowMinX = min(max(visualMidX - (narrowWidth / 2), rect.minX), max(rect.maxX - narrowWidth, rect.minX))

        var path = Path()
        var cursorY = rect.minY

        for band in geometry.narrowBands {
            let bandStart = min(max(band.lowerBound, rect.minY), rect.maxY)
            let bandEnd = min(max(band.upperBound, bandStart), rect.maxY)

            if bandStart > cursorY {
                path.addRect(CGRect(x: rect.minX, y: cursorY, width: rect.width, height: bandStart - cursorY))
            }
            if bandEnd > bandStart {
                path.addRect(CGRect(x: narrowMinX, y: bandStart, width: narrowWidth, height: bandEnd - bandStart))
            }
            cursorY = max(cursorY, bandEnd)
        }

        if cursorY < rect.maxY {
            path.addRect(CGRect(x: rect.minX, y: cursorY, width: rect.width, height: rect.maxY - cursorY))
        }
        return path
    }
}

/// Internal touch-friendly interactive divider wrapper with workspace-space drag tracking,
/// magnetic snapping, haptics, and double-tap reset.
internal struct AraDividerView<DividerContent: View>: View {
    let layout: DividerLayout
    let hitGeometry: DividerHitGeometry
    let configuration: AraConfiguration
    let isDraggingExternally: Bool
    let onBeginDrag: () -> Void
    let onUpdateRatio: (CGFloat) -> Void
    let onEndDrag: () -> Void
    let onDoubleTapReset: () -> Void
    let dividerContent: (AraDividerState) -> DividerContent

    @State private var dragStartRatio: CGFloat?
    @State private var snappedRatio: CGFloat?
    @State private var wasAtBoundary: Bool = false
    @State private var isHovering: Bool = false
    @GestureState private var isGestureActive: Bool = false

    private var isDragging: Bool {
        dragStartRatio != nil || isDraggingExternally
    }

    var body: some View {
        let state = AraDividerState(
            axis: layout.axis,
            isDragging: isDragging,
            isHovering: isHovering,
            snappedRatio: snappedRatio,
            ratio: layout.ratio,
            minRatio: layout.minRatio,
            maxRatio: layout.maxRatio
        )

        ZStack(alignment: .topLeading) {
            dividerContent(state)
                .frame(width: layout.frame.width, height: layout.frame.height)
                .position(
                    x: layout.frame.midX - hitGeometry.hitFrame.minX,
                    y: layout.frame.midY - hitGeometry.hitFrame.minY
                )
                #if os(iOS)
                .hoverEffect(.automatic)
                #endif
        }
        .frame(width: hitGeometry.hitFrame.width, height: hitGeometry.hitFrame.height, alignment: .topLeading)
        .contentShape(DividerHitShape(geometry: hitGeometry))
        .position(x: hitGeometry.hitFrame.midX, y: hitGeometry.hitFrame.midY)
        .highPriorityGesture(dragGesture)
        .onTapGesture(count: 2) {
            AraHaptics.trigger(.reset, enabled: configuration.hapticsEnabled)
            onDoubleTapReset()
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .onChange(of: isGestureActive) { _, active in
            if !active, dragStartRatio != nil {
                finishDrag()
            }
        }
        .onChange(of: isDraggingExternally) { _, active in
            if !active, dragStartRatio != nil {
                resetLocalDragState()
            }
        }
        .onDisappear {
            if dragStartRatio != nil {
                finishDrag()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(layout.axis == .horizontal ? "Horizontal Split Divider" : "Vertical Split Divider")
        .accessibilityValue("\(Int((layout.ratio * 100).rounded())) percent")
        .accessibilityHint("Drag to resize panes, or double-tap to reset to 50 percent.")
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(AraCoordinateSpace.workspace))
            .updating($isGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                let startRatio: CGFloat
                if let existingStart = dragStartRatio {
                    startRatio = existingStart
                } else {
                    startRatio = layout.ratio
                    dragStartRatio = startRatio
                    snappedRatio = nil
                    wasAtBoundary = false
                    onBeginDrag()
                }

                let containerSpan = layout.axis == .horizontal
                    ? layout.containerRect.width
                    : layout.containerRect.height
                let availableSpan = max(containerSpan - configuration.dividerThickness, 1)
                let delta = layout.axis == .horizontal
                    ? value.translation.width
                    : value.translation.height

                let rawRatio = startRatio + (delta / availableSpan)
                let resolution = AraLayoutEngine.resolveDragRatio(
                    rawRatio: rawRatio,
                    minRatio: layout.minRatio,
                    maxRatio: layout.maxRatio,
                    configuration: configuration
                )

                if resolution.snappedTo != snappedRatio {
                    if resolution.snappedTo != nil {
                        AraHaptics.trigger(.snap, enabled: configuration.hapticsEnabled)
                    }
                    snappedRatio = resolution.snappedTo
                }

                if resolution.hitBoundary && !wasAtBoundary {
                    AraHaptics.trigger(.boundary, enabled: configuration.hapticsEnabled)
                }
                wasAtBoundary = resolution.hitBoundary

                onUpdateRatio(resolution.ratio)
            }
            .onEnded { _ in
                finishDrag()
            }
    }

    private func finishDrag() {
        resetLocalDragState()
        onEndDrag()
    }

    private func resetLocalDragState() {
        dragStartRatio = nil
        snappedRatio = nil
        wasAtBoundary = false
    }
}
