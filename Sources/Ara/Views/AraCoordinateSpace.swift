import Foundation

/// Named coordinate space identifier used by Ara for jitter-free divider and pane drag tracking.
public enum AraCoordinateSpace {
    public static let workspace = "com.ara.workspace.coordinateSpace"
}

/// Optional protocol allowing pane models to supply a display title to `AraDefaultPaneChrome`
/// and drag preview cards automatically.
public protocol AraTitledPane {
    var araTitle: String { get }
}

internal func araDisplayTitle<Pane>(for pane: Pane) -> String {
    if let titled = pane as? any AraTitledPane {
        return titled.araTitle
    }
    return String(describing: pane)
}
