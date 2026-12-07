import Foundation

/// Bounded value-type undo/redo stack for workspace snapshots.
public struct UndoHistory<State: Equatable & Sendable>: Sendable {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    public let limit: Int

    public init(limit: Int = 50) {
        self.limit = max(1, limit)
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public var canRedo: Bool {
        !redoStack.isEmpty
    }

    public var undoCount: Int {
        undoStack.count
    }

    public var redoCount: Int {
        redoStack.count
    }

    /// Pushes `previousState` onto the undo stack and clears the redo stack.
    public mutating func record(_ previousState: State) {
        if undoStack.last == previousState {
            return
        }
        undoStack.append(previousState)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        redoStack.removeAll()
    }

    /// Pops the latest undo snapshot, pushing `currentState` onto the redo stack.
    public mutating func undo(from currentState: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(currentState)
        return previous
    }

    /// Pops the latest redo snapshot, pushing `currentState` onto the undo stack.
    public mutating func redo(from currentState: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(currentState)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        return next
    }

    /// Clears all undo and redo entries.
    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
