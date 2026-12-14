# Ara

**Ara** is a SwiftUI-first split-pane windowing library for **iOS 17+ and iPadOS 17+** (with macOS 14+ support) inspired by **Rex** and Ghostty's immutable split-tree architecture.

It lets users split, resize, drag-and-drop re-dock, swap, zoom, and navigate panes freely on both **iPhone** and **iPad** while preserving every pane's live SwiftUI `@State` and `UIViewRepresentable` sessions.

## Features

- **Recursive Binary Split Tree (`SplitTree<Pane>`)**: Split any pane horizontally or vertically (`.leading`, `.trailing`, `.top`, `.bottom`), close/collapse siblings, equalize nested trees proportionally, swap, and move panes atomically.
- **State-Preserving Layout**: Renders all leaf panes in a flat `ForEach` positioned by a pure `AraLayoutEngine` — splitting, closing siblings, re-docking, or zooming never destroys existing pane state.
- **Touch-First Resizing**: Generous invisible touch hit-slop (`dividerHitSlop`), jitter-free workspace-space dragging, magnetic snap points (`25% / 33% / 50% / 67% / 75%`), double-tap to reset to 50/50, and UIKit haptic feedback.
- **Touch Drag-and-Drop Docking & Swapping**: Drag any pane's chrome header (or attach `.araPaneDragHandle(context)` to custom chrome) to preview and commit 5-zone targeting (Left / Right / Top / Bottom split dock or Center swap) plus full-span outer workspace edge docking.
- **Universal iPhone & iPad Ergonomics**: Splitting works on every screen size with three configurable `CompactOverflowPolicy` modes: `.proportionalShrink`, `.scrollableCanvas`, and Rex-style `.focusedOnly`, plus `AraSplitAxisPolicy.phoneOrientationAdaptive` (default) which restricts iPhone portrait to vertical splits, iPhone landscape to horizontal splits, and leaves iPadOS unrestricted.
- **Undo/Redo & Persistence**: Drag-coalesced undo/redo history and `Codable` `WorkspaceSnapshot<Pane>` JSON serialization.
- **Customizable Chrome, Dividers & Keyboard Shortcuts**: Ships with sleek defaults, full `ViewBuilder` hooks, and optional hardware keyboard shortcuts (`.araKeyboardShortcuts`).

## Installation

Add Ara via Swift Package Manager:

```swift
dependencies: [
    .package(url: "https://github.com/tommyming/ara.git", branch: "main")
]
```

## Quick Start

```swift
import Ara
import SwiftUI

struct SessionPane: Identifiable, Hashable, Codable, Sendable, AraTitledPane {
    let id: UUID
    var title: String
    var araTitle: String { title }
}

struct WorkspaceScreen: View {
    @State private var controller = AraWorkspaceController(
        initialPane: SessionPane(id: UUID(), title: "Shell 1")
    )

    var body: some View {
        AraWorkspaceView(
            controller: controller,
            paneFactory: { SessionPane(id: UUID(), title: "New Pane") }
        ) { pane, context in
            MySessionView(pane: pane, isFocused: context.isFocused)
        }
        .araConfiguration(.init(
            dividerThickness: 4,
            dividerHitSlop: 28,
            minimumPaneSize: CGSize(width: 120, height: 100),
            compactOverflowPolicy: .proportionalShrink,
            dragAndDropEnabled: true,
            splitAxisPolicy: .phoneOrientationAdaptive
        ))
        .araKeyboardShortcuts(
            controller: controller,
            paneFactory: { SessionPane(id: UUID(), title: "New Pane") }
        )
    }
}
```

## Custom Chrome & Drag Handles

```swift
AraWorkspaceView(
    controller: controller,
    paneFactory: { makePane() },
    content: { pane, context in
        MyPaneBody(pane: pane)
    },
    chrome: { pane, context in
        HStack {
            Label(pane.title, systemImage: "line.3.horizontal")
                .araPaneDragHandle(context) // Turns any view into a touch drag handle
            Spacer()
            Button("Zoom") { context.toggleZoom() }
        }
        .padding(.horizontal, 8)
    }
)
```

## Persistence

```swift
// Save
let data = try controller.encodeSnapshot()

// Restore
try controller.restoreSnapshot(from: data)
```

## Demo App & Testing

- Open [Examples/AraDemo/AraDemo.xcodeproj](Examples/AraDemo/AraDemo.xcodeproj) in Xcode and run on any iPhone or iPad simulator.
- Run native Swift Package tests:
  ```bash
  swift test
  ```
- Run tests on iOS Simulator:
  ```bash
  xcodebuild test -scheme Ara -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
  ```
