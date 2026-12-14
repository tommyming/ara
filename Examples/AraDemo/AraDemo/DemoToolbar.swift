import Ara
import SwiftUI

enum DemoLayoutPreset: String, CaseIterable, Identifiable {
    case single = "Single"
    case twoColumn = "2-Column"
    case ideThreePane = "IDE 3-Pane"
    case grid2x2 = "2×2 Grid"

    var id: String { rawValue }
}

struct DemoToolbar: View {
    let controller: AraWorkspaceController<DemoPane>
    @Binding var overflowPolicy: CompactOverflowPolicy
    @Binding var splitAxisPolicy: AraSplitAxisPolicy
    @Binding var dragActivation: AraPaneDragActivation
    let onSplit: (SplitDirection) -> Void
    let onApplyPreset: (DemoLayoutPreset) -> Void
    let onSaveLayout: () -> Void
    let onRestoreLayout: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Split actions
                if controller.allowedSplitAxes.allows(.horizontal) {
                    toolbarButton("Split R", systemImage: "rectangle.split.2x1") {
                        onSplit(.trailing)
                    }
                }

                if controller.allowedSplitAxes.allows(.vertical) {
                    toolbarButton("Split D", systemImage: "rectangle.split.1x2") {
                        onSplit(.bottom)
                    }
                }

                toolbarButton("Equalize", systemImage: "equal.square") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        controller.equalize()
                    }
                }
                .disabled(controller.paneCount < 2)

                toolbarButton(
                    controller.isZoomed ? "Restore" : "Zoom",
                    systemImage: controller.isZoomed
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right"
                ) {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        controller.toggleZoom()
                    }
                }
                .disabled(controller.paneCount < 2 && !controller.isZoomed)

                Divider()
                    .frame(height: 20)

                // Undo / Redo
                iconOnlyButton("Undo", systemImage: "arrow.uturn.backward") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        _ = controller.undo()
                    }
                }
                .disabled(!controller.canUndo)

                iconOnlyButton("Redo", systemImage: "arrow.uturn.forward") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        _ = controller.redo()
                    }
                }
                .disabled(!controller.canRedo)

                Divider()
                    .frame(height: 20)

                // Compact overflow policy picker
                Menu {
                    Picker("Overflow Mode", selection: $overflowPolicy) {
                        Label("Proportional Shrink", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            .tag(CompactOverflowPolicy.proportionalShrink)
                        Label("Scrollable Canvas", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                            .tag(CompactOverflowPolicy.scrollableCanvas)
                        Label("Compact Focus Mode", systemImage: "rectangle.stack")
                            .tag(CompactOverflowPolicy.focusedOnly)
                    }

                    Divider()

                    Picker("Split Axis Policy", selection: $splitAxisPolicy) {
                        Text("Adaptive (iPhone)")
                            .tag(AraSplitAxisPolicy.phoneOrientationAdaptive)
                        Text("Unrestricted")
                            .tag(AraSplitAxisPolicy.unrestricted)
                        Text("Horizontal Only")
                            .tag(AraSplitAxisPolicy.horizontalOnly)
                        Text("Vertical Only")
                            .tag(AraSplitAxisPolicy.verticalOnly)
                    }

                    Divider()

                    Button {
                        dragActivation = dragActivation == .immediateOnHandle
                            ? .longPress(duration: 0.22)
                            : .immediateOnHandle
                    } label: {
                        Label(
                            dragActivation == .immediateOnHandle
                                ? "Drag: Immediate (Switch to Long-Press)"
                                : "Drag: Long-Press (Switch to Immediate)",
                            systemImage: "hand.draw"
                        )
                    }
                } label: {
                    pillLabel(overflowLabel, systemImage: "iphone.gen3")
                }

                // Presets
                Menu {
                    ForEach(DemoLayoutPreset.allCases) { preset in
                        Button(preset.rawValue) {
                            onApplyPreset(preset)
                        }
                    }
                } label: {
                    pillLabel("Presets", systemImage: "square.grid.2x2")
                }

                // Persistence
                Menu {
                    Button("Save Layout Snapshot", systemImage: "square.and.arrow.down") {
                        onSaveLayout()
                    }
                    Button("Restore Saved Snapshot", systemImage: "arrow.counterclockwise") {
                        onRestoreLayout()
                    }
                } label: {
                    pillLabel("State", systemImage: "externaldrive")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.1))
                .frame(height: 0.5)
        }
    }

    private var overflowLabel: String {
        switch overflowPolicy {
        case .proportionalShrink: "Shrink"
        case .scrollableCanvas: "Scroll"
        case .focusedOnly: "Focus"
        }
    }

    private func toolbarButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            pillLabel(title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }

    private func iconOnlyButton(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .frame(width: 30, height: 28)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func pillLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
