import Ara
import SwiftUI

/// Interactive stateful pane view that demonstrates state preservation across splits,
/// resizes, drag-and-drop re-docking, and zoom/restore transitions.
struct DemoPaneContentView: View {
    let pane: DemoPane
    let context: AraPaneContext<DemoPane>

    // Local @State intentionally lives inside the pane view to prove Ara preserves view identity.
    @State private var counter: Int = 0
    @State private var notesText: String = "Type here, then split or drag this pane's header to re-dock — your text stays intact!"
    @State private var commandLines: [String] = [
        "$ ara attach dev-session",
        "connected to host (arm64-apple-ios)",
        "$ ara status --panes",
        "identity-preserving layout active"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            paneStatusBanner

            switch pane.kind {
            case .terminal:
                terminalBody
            case .notes:
                notesBody
            case .logs:
                logsBody
            case .inspector:
                inspectorBody
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(paneBackground)
    }

    private var paneBackground: some View {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    private var paneStatusBanner: some View {
        HStack(spacing: 8) {
            Label(pane.kind.displayName, systemImage: pane.kind.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(pane.kind.accentColor)

            Spacer(minLength: 4)

            Text("State #\(counter)")
                .font(.caption2.monospacedDigit().weight(.medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(pane.kind.accentColor.opacity(0.14), in: Capsule())
                .foregroundStyle(pane.kind.accentColor)

            Button {
                counter += 1
                commandLines.append("$ tick --count \(counter)")
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.caption)
                    .foregroundStyle(pane.kind.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Increment pane state counter")
        }
    }

    private var terminalBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(commandLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(line.hasPrefix("$") ? pane.kind.accentColor : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(8)
        }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var notesBody: some View {
        TextEditor(text: $notesText)
            .font(.footnote)
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var logsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                logRow(level: "INFO", message: "Pane \(pane.title) mounted")
                logRow(level: "INFO", message: "Focus: \(context.isFocused ? "active" : "idle")")
                logRow(level: "INFO", message: "Total panes in tree: \(context.paneCount)")
                logRow(level: "INFO", message: "Drag header to swap or dock edges")
                if counter > 0 {
                    logRow(level: "EVENT", message: "Counter incremented \(counter)x (preserved!)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func logRow(level: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(level)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(level == "EVENT" ? .orange : .cyan)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var inspectorBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                inspectorRow("Focused", value: context.isFocused ? "Yes" : "No")
                inspectorRow("Zoomed", value: context.isZoomed ? "Yes" : "No")
                inspectorRow("Draggable", value: context.canDrag ? "Yes" : "No")
                inspectorRow("Panes", value: "\(context.paneCount)")
                inspectorRow("Counter", value: "\(counter)")

                Divider()

                Text("Tip: Drag any pane's top header onto another pane's center to swap, or onto an edge to re-dock.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func inspectorRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
    }
}
