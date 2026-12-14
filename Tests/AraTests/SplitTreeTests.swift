import CoreGraphics
import Foundation
import Testing
@testable import Ara

private struct TestPane: Identifiable, Hashable, Codable, Sendable, AraTitledPane {
    let id: String
    var title: String

    init(_ id: String, title: String? = nil) {
        self.id = id
        self.title = title ?? id
    }

    var araTitle: String { title }
}

@Suite("SplitTree")
struct SplitTreeTests {
    @Test("Split in all four directions places panes in expected order and axis")
    func splitAllDirections() {
        let a = TestPane("A")
        let b = TestPane("B")

        let trailing = SplitTree(pane: a).split(paneID: "A", direction: .trailing, newPane: b)
        #expect(trailing.leaves.map(\.id) == ["A", "B"])
        if case .split(_, let axis, let ratio, _, _) = trailing.root {
            #expect(axis == .horizontal)
            #expect(abs(ratio - 0.5) < 0.0001)
        } else {
            Issue.record("Expected split root for trailing")
        }

        let leading = SplitTree(pane: a).split(paneID: "A", direction: .leading, newPane: b)
        #expect(leading.leaves.map(\.id) == ["B", "A"])

        let top = SplitTree(pane: a).split(paneID: "A", direction: .top, newPane: b)
        #expect(top.leaves.map(\.id) == ["B", "A"])
        if case .split(_, let axis, _, _, _) = top.root {
            #expect(axis == .vertical)
        } else {
            Issue.record("Expected split root for top")
        }

        let bottom = SplitTree(pane: a).split(paneID: "A", direction: .bottom, newPane: b)
        #expect(bottom.leaves.map(\.id) == ["A", "B"])
    }

    @Test("Splitting rejects duplicate pane IDs")
    func rejectDuplicatePaneID() {
        let a = TestPane("A")
        let duplicate = TestPane("A", title: "Duplicate")
        let tree = SplitTree(pane: a)
        let result = tree.split(paneID: "A", direction: .trailing, newPane: duplicate)
        #expect(result == tree)
        #expect(result.leafCount == 1)
    }

    @Test("Closing a pane collapses its parent split and promotes its sibling")
    func closeCollapsesParent() {
        let tree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"))
            .split(paneID: "B", direction: .bottom, newPane: TestPane("C"))

        #expect(tree.leafCount == 3)
        let afterCloseB = tree.close(paneID: "B")
        #expect(afterCloseB.leaves.map(\.id) == ["A", "C"])
        #expect(afterCloseB.splitIDs.count == 1)

        let afterCloseA = afterCloseB.close(paneID: "A")
        #expect(afterCloseA.leaves.map(\.id) == ["C"])
        #expect(afterCloseA.splitIDs.isEmpty)

        let empty = afterCloseA.close(paneID: "C")
        #expect(empty.isEmpty)
        #expect(empty.leafCount == 0)
    }

    @Test("Equalize distributes equal widths across 3 nested horizontal splits")
    func equalizeThreeColumnStrip() {
        let s1 = SplitID()
        let s2 = SplitID()
        let tree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"), ratio: 0.7, splitID: s1)
            .split(paneID: "B", direction: .trailing, newPane: TestPane("C"), ratio: 0.8, splitID: s2)

        let equalized = tree.equalize()
        let r1 = equalized.ratio(for: s1) ?? 0
        let r2 = equalized.ratio(for: s2) ?? 0

        #expect(abs(r1 - (1.0 / 3.0)) < 0.0001)
        #expect(abs(r2 - 0.5) < 0.0001)
    }

    @Test("Swap exchanges two leaves while preserving tree structure and ratios")
    func swapLeaves() {
        let s1 = SplitID()
        let tree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"), ratio: 0.35, splitID: s1)
            .split(paneID: "B", direction: .bottom, newPane: TestPane("C"), ratio: 0.65)

        let swapped = tree.swap("A", "C")
        #expect(swapped.leaves.map(\.id) == ["C", "B", "A"])
        #expect(abs((swapped.ratio(for: s1) ?? 0) - 0.35) < 0.0001)
    }

    @Test("Move supports swap, 4-direction split dock, workspace edge dock, and self-drop no-op")
    func moveOperations() {
        let tree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"))
            .split(paneID: "B", direction: .bottom, newPane: TestPane("C"))

        // Self-drop is a no-op
        #expect(tree.move(paneID: "A", to: .split(targetPaneID: "A", direction: .bottom)) == tree)
        #expect(tree.move(paneID: "A", to: .swap(targetPaneID: "A")) == tree)

        // Swap via move
        let movedSwap = tree.move(paneID: "A", to: .swap(targetPaneID: "C"))
        #expect(movedSwap.leaves.map(\.id) == ["C", "B", "A"])

        // Dock A below C
        let movedSplit = tree.move(paneID: "A", to: .split(targetPaneID: "C", direction: .bottom))
        #expect(movedSplit.leaves.map(\.id) == ["B", "C", "A"])
        #expect(movedSplit.splitIDs.count == 2)

        // Dock C full-width across top edge of workspace
        let movedTopEdge = tree.move(paneID: "C", to: .workspaceEdge(direction: .top), ratio: 0.3)
        #expect(movedTopEdge.leaves.map(\.id) == ["C", "A", "B"])
        if case .split(_, let axis, let ratio, let first, _) = movedTopEdge.root {
            #expect(axis == .vertical)
            #expect(abs(ratio - 0.3) < 0.0001)
            #expect(first.leaves.map(\.id) == ["C"])
        } else {
            Issue.record("Expected vertical root split for top workspace edge dock")
        }

        // Dock A full-width across bottom edge of workspace
        let movedBottomEdge = tree.move(paneID: "A", to: .workspaceEdge(direction: .bottom), ratio: 0.3)
        #expect(movedBottomEdge.leaves.map(\.id) == ["B", "C", "A"])
        if case .split(_, let axis, let ratio, _, let second) = movedBottomEdge.root {
            #expect(axis == .vertical)
            #expect(abs(ratio - 0.7) < 0.0001)
            #expect(second.leaves.map(\.id) == ["A"])
        } else {
            Issue.record("Expected vertical root split for bottom workspace edge dock")
        }
    }

    @Test("Codable round-trip preserves deeply nested split tree exactly")
    func codableRoundTrip() throws {
        let tree = SplitTree(pane: TestPane("A", title: "Shell"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B", title: "Logs"), ratio: 0.42)
            .split(paneID: "B", direction: .bottom, newPane: TestPane("C", title: "Notes"), ratio: 0.61)
            .split(paneID: "A", direction: .top, newPane: TestPane("D", title: "Top"), ratio: 0.25)

        let data = try JSONEncoder().encode(tree)
        let decoded = try JSONDecoder().decode(SplitTree<TestPane>.self, from: data)
        #expect(decoded == tree)
    }

    @Test("Reoriented tree updates all split axes while preserving split IDs, ratios, and leaf order")
    func reorientedChangesAllSplitAxesWhilePreservingIdentityAndRatios() {
        let s1 = SplitID()
        let s2 = SplitID()
        let tree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"), ratio: 0.35, splitID: s1)
            .split(paneID: "B", direction: .bottom, newPane: TestPane("C"), ratio: 0.65, splitID: s2)

        let verticalTree = tree.reoriented(to: .vertical)
        #expect(verticalTree.leaves.map(\.id) == ["A", "B", "C"])
        #expect(verticalTree.splitIDs == [s1, s2])
        #expect(abs((verticalTree.ratio(for: s1) ?? 0) - 0.35) < 0.0001)
        #expect(abs((verticalTree.ratio(for: s2) ?? 0) - 0.65) < 0.0001)
        if case .split(_, let rootAxis, _, _, let second) = verticalTree.root,
           case .split(_, let childAxis, _, _, _) = second {
            #expect(rootAxis == .vertical)
            #expect(childAxis == .vertical)
        } else {
            Issue.record("Expected nested vertical splits")
        }

        let horizontalTree = verticalTree.reoriented(to: .horizontal)
        #expect(horizontalTree.leaves.map(\.id) == ["A", "B", "C"])
        #expect(horizontalTree.splitIDs == [s1, s2])
        if case .split(_, let rootAxis, _, _, let second) = horizontalTree.root,
           case .split(_, let childAxis, _, _, _) = second {
            #expect(rootAxis == .horizontal)
            #expect(childAxis == .horizontal)
        } else {
            Issue.record("Expected nested horizontal splits")
        }
    }

    @Test("Splitting and moving reject duplicate SplitIDs")
    func rejectsDuplicateSplitIDsOnSplitAndMove() {
        let s1 = SplitID()
        let s2 = SplitID()
        let twoTree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"), splitID: s1)

        #expect(twoTree.split(paneID: "B", direction: .bottom, newPane: TestPane("C"), splitID: s1) == twoTree)

        let threeTree = twoTree
            .split(paneID: "B", direction: .bottom, newPane: TestPane("C"), splitID: s2)

        #expect(threeTree.move(paneID: "A", to: .split(targetPaneID: "C", direction: .bottom), splitID: s2) == threeTree)
        #expect(threeTree.move(paneID: "A", to: .workspaceEdge(direction: .top), splitID: s2) == threeTree)
    }

    @Test("Codable decoding clamps ratios and rejects duplicate pane or split IDs")
    func codableValidatesRatiosAndRejectsDuplicateIDs() throws {
        let splitID = SplitID(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)

        let lowRatioJSON = """
        {"root":{"type":"split","id":{"rawValue":"00000000-0000-0000-0000-000000000001"},"axis":"horizontal","ratio":-5.0,"first":{"type":"leaf","pane":{"id":"A","title":"A"}},"second":{"type":"leaf","pane":{"id":"B","title":"B"}}}}
        """
        let decodedLow = try JSONDecoder().decode(SplitTree<TestPane>.self, from: Data(lowRatioJSON.utf8))
        #expect(decodedLow.ratio(for: splitID) == SplitTree<TestPane>.modelRatioRange.lowerBound)

        let highRatioJSON = """
        {"root":{"type":"split","id":{"rawValue":"00000000-0000-0000-0000-000000000001"},"axis":"horizontal","ratio":5.0,"first":{"type":"leaf","pane":{"id":"A","title":"A"}},"second":{"type":"leaf","pane":{"id":"B","title":"B"}}}}
        """
        let decodedHigh = try JSONDecoder().decode(SplitTree<TestPane>.self, from: Data(highRatioJSON.utf8))
        #expect(decodedHigh.ratio(for: splitID) == SplitTree<TestPane>.modelRatioRange.upperBound)

        let dupPaneJSON = """
        {"root":{"type":"split","id":{"rawValue":"00000000-0000-0000-0000-000000000001"},"axis":"horizontal","ratio":0.5,"first":{"type":"leaf","pane":{"id":"DUP","title":"One"}},"second":{"type":"leaf","pane":{"id":"DUP","title":"Two"}}}}
        """
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(SplitTree<TestPane>.self, from: Data(dupPaneJSON.utf8))
        }

        let dupSplitJSON = """
        {"root":{"type":"split","id":{"rawValue":"00000000-0000-0000-0000-000000000001"},"axis":"horizontal","ratio":0.5,"first":{"type":"leaf","pane":{"id":"A","title":"A"}},"second":{"type":"split","id":{"rawValue":"00000000-0000-0000-0000-000000000001"},"axis":"vertical","ratio":0.5,"first":{"type":"leaf","pane":{"id":"B","title":"B"}},"second":{"type":"leaf","pane":{"id":"C","title":"C"}}}}}
        """
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(SplitTree<TestPane>.self, from: Data(dupSplitJSON.utf8))
        }
    }

    @Test("Move allocates ratio consistently to the moved pane across split and workspaceEdge")
    func moveAllocatesRatioConsistentlyToMovedPane() {
        let s1 = SplitID()
        let tree = SplitTree(pane: TestPane("A"))
            .split(paneID: "A", direction: .trailing, newPane: TestPane("B"))

        let movedTrailing = tree.move(paneID: "A", to: .split(targetPaneID: "B", direction: .trailing), ratio: 0.3, splitID: s1)
        #expect(abs((movedTrailing.ratio(for: s1) ?? 0) - 0.7) < 0.0001)

        let movedLeading = tree.move(paneID: "A", to: .split(targetPaneID: "B", direction: .leading), ratio: 0.3, splitID: s1)
        #expect(abs((movedLeading.ratio(for: s1) ?? 0) - 0.3) < 0.0001)

        let movedBottom = tree.move(paneID: "A", to: .split(targetPaneID: "B", direction: .bottom), ratio: 0.3, splitID: s1)
        #expect(abs((movedBottom.ratio(for: s1) ?? 0) - 0.7) < 0.0001)

        let movedTop = tree.move(paneID: "A", to: .split(targetPaneID: "B", direction: .top), ratio: 0.3, splitID: s1)
        #expect(abs((movedTop.ratio(for: s1) ?? 0) - 0.3) < 0.0001)
    }
}
