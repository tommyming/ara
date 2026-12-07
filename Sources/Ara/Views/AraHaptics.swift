import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
internal enum AraHaptics {
    enum FeedbackKind {
        case snap
        case boundary
        case dragStart
        case dropTargetChanged
        case dropCommit
        case reset
    }

    static func trigger(_ kind: FeedbackKind, enabled: Bool) {
        guard enabled else { return }
        #if canImport(UIKit) && !os(watchOS)
        switch kind {
        case .snap, .reset:
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred(intensity: 0.7)
        case .boundary:
            let generator = UIImpactFeedbackGenerator(style: .rigid)
            generator.impactOccurred(intensity: 0.8)
        case .dragStart:
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
        case .dropTargetChanged:
            let generator = UISelectionFeedbackGenerator()
            generator.selectionChanged()
        case .dropCommit:
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred(intensity: 0.85)
        }
        #endif
    }
}
