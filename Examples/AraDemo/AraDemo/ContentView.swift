import Ara
import SwiftUI

struct ContentView: View {
    private static let savedSnapshotKey = "com.ara.demo.savedSnapshot"

    @State private var controller: AraWorkspaceController<DemoPane>
    @State private var nextPaneIndex: Int = 3
    @State private var overflowPolicy: CompactOverflowPolicy = .proportionalShrink
    @State private var splitAxisPolicy: AraSplitAxisPolicy = .phoneOrientationAdaptive
    @State private var dragActivation: AraPaneDragActivation = .immediateOnHandle
    @State private var statusBanner: String?
    @State private var bannerDismissTask: Task<Void, Never>?

    init() {
        let terminal = DemoPane(title: "Shell 1", kind: .terminal)
        let notes = DemoPane(title: "Notes 2", kind: .notes)
        let tree = SplitTree(pane: terminal)
            .split(paneID: terminal.id, direction: .trailing, newPane: notes, ratio: 0.5)
        let snapshot = WorkspaceSnapshot(tree: tree, focusedPaneID: terminal.id)
        _controller = State(initialValue: AraWorkspaceController(snapshot: snapshot))
    }

    private var configuration: AraConfiguration {
        AraConfiguration(
            dividerThickness: 4,
            dividerHitSlop: 28,
            snapRatios: [0.25, 1.0 / 3.0, 0.5, 2.0 / 3.0, 0.75],
            snapThreshold: 0.025,
            minimumPaneSize: CGSize(width: 120, height: 100),
            absoluteMinimumSpan: 48,
            compactOverflowPolicy: overflowPolicy,
            compactWidthThreshold: 500,
            hiddenPaneLifecycle: .keepAlive,
            hapticsEnabled: true,
            dragAndDropEnabled: true,
            paneDragActivation: dragActivation,
            unfocusedPaneDimming: 0.04,
            splitAxisPolicy: splitAxisPolicy
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            DemoToolbar(
                controller: controller,
                overflowPolicy: $overflowPolicy,
                splitAxisPolicy: $splitAxisPolicy,
                dragActivation: $dragActivation,
                onSplit: { direction in
                    withAnimation(configuration.resizeAnimation) {
                        _ = controller.splitFocused(direction, with: makeNextPane())
                    }
                },
                onApplyPreset: applyPreset,
                onSaveLayout: saveLayout,
                onRestoreLayout: restoreLayout
            )

            AraWorkspaceView(
                controller: controller,
                paneFactory: { makeNextPane() }
            ) { pane, context in
                DemoPaneContentView(pane: pane, context: context)
            }
            .araConfiguration(configuration)
            .araKeyboardShortcuts(controller: controller, paneFactory: { makeNextPane() })
        }
        .overlay(alignment: .bottom) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.accentColor, in: Capsule(style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func makeNextPane() -> DemoPane {
        let kinds = DemoPaneKind.allCases
        let kind = kinds[(nextPaneIndex - 1) % kinds.count]
        let pane = DemoPane(title: "\(kind.displayName) \(nextPaneIndex)", kind: kind)
        nextPaneIndex += 1
        return pane
    }

    private func applyPreset(_ preset: DemoLayoutPreset) {
        let newSnapshot: WorkspaceSnapshot<DemoPane>
        switch preset {
        case .single:
            let p1 = DemoPane(title: "Shell 1", kind: .terminal)
            newSnapshot = WorkspaceSnapshot(tree: SplitTree(pane: p1), focusedPaneID: p1.id)
            nextPaneIndex = 2

        case .twoColumn:
            let p1 = DemoPane(title: "Shell 1", kind: .terminal)
            let p2 = DemoPane(title: "Notes 2", kind: .notes)
            let tree = SplitTree(pane: p1).split(paneID: p1.id, direction: .trailing, newPane: p2)
            newSnapshot = WorkspaceSnapshot(tree: tree, focusedPaneID: p1.id)
            nextPaneIndex = 3

        case .ideThreePane:
            let p1 = DemoPane(title: "Shell 1", kind: .terminal)
            let p2 = DemoPane(title: "Notes 2", kind: .notes)
            let p3 = DemoPane(title: "Logs 3", kind: .logs)
            let tree = SplitTree(pane: p1)
                .split(paneID: p1.id, direction: .trailing, newPane: p2, ratio: 0.45)
                .split(paneID: p2.id, direction: .bottom, newPane: p3, ratio: 0.6)
            newSnapshot = WorkspaceSnapshot(tree: tree, focusedPaneID: p1.id)
            nextPaneIndex = 4

        case .grid2x2:
            let p1 = DemoPane(title: "Shell 1", kind: .terminal)
            let p2 = DemoPane(title: "Notes 2", kind: .notes)
            let p3 = DemoPane(title: "Logs 3", kind: .logs)
            let p4 = DemoPane(title: "Inspector 4", kind: .inspector)
            let tree = SplitTree(pane: p1)
                .split(paneID: p1.id, direction: .trailing, newPane: p2)
                .split(paneID: p1.id, direction: .bottom, newPane: p3)
                .split(paneID: p2.id, direction: .bottom, newPane: p4)
            newSnapshot = WorkspaceSnapshot(tree: tree, focusedPaneID: p1.id)
            nextPaneIndex = 5
        }

        withAnimation(configuration.resizeAnimation) {
            controller.reset(to: newSnapshot, clearHistory: false)
        }
        showBanner("Applied \(preset.rawValue) preset")
    }

    private func saveLayout() {
        do {
            let data = try controller.encodeSnapshot()
            UserDefaults.standard.set(data, forKey: Self.savedSnapshotKey)
            showBanner("Saved layout (\(data.count) bytes)")
        } catch {
            showBanner("Save failed: \(error.localizedDescription)")
        }
    }

    private func restoreLayout() {
        guard let data = UserDefaults.standard.data(forKey: Self.savedSnapshotKey) else {
            showBanner("No saved snapshot yet")
            return
        }
        do {
            try withAnimation(configuration.resizeAnimation) {
                try controller.restoreSnapshot(from: data)
            }
            nextPaneIndex = nextAvailablePaneIndex(for: controller.orderedLeaves)
            showBanner("Restored saved layout")
        } catch {
            showBanner("Restore failed: \(error.localizedDescription)")
        }
    }

    private func nextAvailablePaneIndex(for leaves: [DemoPane]) -> Int {
        let maxParsedIndex = leaves.compactMap { pane in
            pane.title.split(separator: " ").last.flatMap { Int($0) }
        }.max() ?? 0
        return max(leaves.count, maxParsedIndex) + 1
    }

    private func showBanner(_ text: String) {
        bannerDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            statusBanner = text
        }
        bannerDismissTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                statusBanner = nil
            }
        }
    }
}

#Preview {
    ContentView()
}
