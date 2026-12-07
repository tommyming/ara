import Ara
import SwiftUI

enum DemoPaneKind: String, Codable, Hashable, Sendable, CaseIterable {
    case terminal
    case notes
    case logs
    case inspector

    var displayName: String {
        switch self {
        case .terminal: "Shell"
        case .notes: "Notes"
        case .logs: "Logs"
        case .inspector: "Inspector"
        }
    }

    var systemImage: String {
        switch self {
        case .terminal: "terminal"
        case .notes: "note.text"
        case .logs: "list.bullet.rectangle"
        case .inspector: "slider.horizontal.3"
        }
    }

    var accentColor: Color {
        switch self {
        case .terminal: .green
        case .notes: .orange
        case .logs: .cyan
        case .inspector: .purple
        }
    }
}

struct DemoPane: Identifiable, Hashable, Codable, Sendable, AraTitledPane {
    let id: UUID
    var title: String
    var kind: DemoPaneKind

    init(id: UUID = UUID(), title: String, kind: DemoPaneKind) {
        self.id = id
        self.title = title
        self.kind = kind
    }

    var araTitle: String { title }
}
