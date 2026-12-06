import Foundation
import Observation
import Operations

/// Undo and redo for a window's file operations.
///
/// It doesn't use `UndoManager`: operations finish asynchronously, while `UndoManager` only treats
/// registrations made synchronously inside an undo as redo actions. Here each step simply stores
/// the requests that reverse it, computed from the journal of what really happened.
@MainActor
@Observable
public final class OperationHistory {
    struct Entry {
        let title: String
        let requests: [OperationRequest]
    }

    private(set) var undoStack: [Entry] = []
    private(set) var redoStack: [Entry] = []
    /// `true` while an undo or redo runs, so it can't be started twice.
    public private(set) var isBusy = false

    @ObservationIgnored private let center: OperationsCenter
    private let limit = 50

    init(center: OperationsCenter) {
        self.center = center
    }

    /// What Undo would undo, for the menu ("Undo Copy “a.txt”…"), or `nil` if nothing.
    public var undoTitle: String? {
        isBusy ? nil : undoStack.last?.title
    }

    /// What Redo would redo, or `nil` if nothing.
    public var redoTitle: String? {
        isBusy ? nil : redoStack.last?.title
    }

    /// Runs a user's request and makes it undoable once it finished (even partly).
    @discardableResult
    func run(_ request: OperationRequest) async -> OperationResult {
        let title = OperationTitle.make(for: request)
        let id = await center.run(request, title: title)
        let result = await center.result(of: id)
        let inverse = UndoPlanner.inverse(of: request, journal: result.journal)
        guard !inverse.isEmpty else { return result }
        undoStack.append(Entry(title: title, requests: inverse))
        if undoStack.count > limit {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        return result
    }

    /// Undoes the last operation.
    public func undo() async {
        guard !isBusy, let entry = undoStack.popLast() else { return }
        if let reverse = await perform(entry) {
            redoStack.append(reverse)
        }
    }

    /// Redoes the last undone operation.
    public func redo() async {
        guard !isBusy, let entry = redoStack.popLast() else { return }
        if let reverse = await perform(entry) {
            undoStack.append(reverse)
        }
    }

    /// Runs an entry's requests in order and returns the entry that reverses them.
    private func perform(_ entry: Entry) async -> Entry? {
        isBusy = true
        defer { isBusy = false }
        var reverse: [OperationRequest] = []
        for request in entry.requests {
            let id = await center.run(request, title: OperationTitle.make(for: request))
            let result = await center.result(of: id)
            reverse = UndoPlanner.inverse(of: request, journal: result.journal) + reverse
            guard case .completed = result.state else { break }
        }
        return reverse.isEmpty ? nil : Entry(title: entry.title, requests: reverse)
    }
}
