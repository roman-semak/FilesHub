import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// Two in-memory providers with a folder each, and helpers to fill and inspect them.
struct CompareFixture {
    let leftDisk = InMemoryProvider(id: ProviderID("left"), chunkSize: 4)
    let rightDisk = InMemoryProvider(id: ProviderID("right"), chunkSize: 3)
    let leftRoot: VFSPath
    let rightRoot: VFSPath
    static let base = Date(timeIntervalSince1970: 1_700_000_000)

    init() async throws {
        leftRoot = try VFSPath("/L")
        rightRoot = try VFSPath("/R")
        try await leftDisk.makeDirectory(leftRoot)
        try await rightDisk.makeDirectory(rightRoot)
    }

    var left: Location {
        Location(leftDisk, leftRoot)
    }

    var right: Location {
        Location(rightDisk, rightRoot)
    }

    /// Puts a file (`"dir/a.txt"`) or folder (`"dir/"`) under a root. `age` is seconds after `base`.
    func put(_ relative: String, _ content: String = "", age: TimeInterval = 0, on side: CompareSide) async throws {
        let provider: any FileSystemProvider = side == .left ? leftDisk : rightDisk
        var path = side == .left ? leftRoot : rightRoot
        let parts = relative.split(separator: "/").map(String.init)
        for (index, part) in parts.enumerated() {
            path = try path.appending(part)
            let isLast = index == parts.count - 1
            if isLast, !relative.hasSuffix("/") {
                let options = WriteOptions(overwrite: true, modified: Self.base.addingTimeInterval(age))
                try await provider.writeAll(path, data: Data(content.utf8), options: options)
            } else if await (try? provider.stat(path)) == nil {
                try await provider.makeDirectory(path)
            }
        }
    }

    /// Puts the same file on both sides.
    func putBoth(_ relative: String, _ content: String = "", age: TimeInterval = 0) async throws {
        try await put(relative, content, age: age, on: .left)
        try await put(relative, content, age: age, on: .right)
    }

    func compare(_ options: CompareOptions = CompareOptions()) async throws -> CompareResult {
        try await FolderComparer(options: options).compare(left, right)
    }

    /// Text of a file under a root, or `nil` if missing.
    func text(_ relative: String, on side: CompareSide) async -> String? {
        let provider: any FileSystemProvider = side == .left ? leftDisk : rightDisk
        let root = side == .left ? leftRoot : rightRoot
        var path = root
        for part in relative.split(separator: "/") {
            guard let next = try? path.appending(String(part)) else { return nil }
            path = next
        }
        guard let data = try? await provider.readAll(path) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    func exists(_ relative: String, on side: CompareSide) async -> Bool {
        let provider: any FileSystemProvider = side == .left ? leftDisk : rightDisk
        var path = side == .left ? leftRoot : rightRoot
        for part in relative.split(separator: "/") {
            guard let next = try? path.appending(String(part)) else { return false }
            path = next
        }
        return await (try? provider.stat(path)) != nil
    }
}

extension CompareResult {
    /// Statuses by relative path string, for every entry in the tree.
    var statuses: [String: CompareStatus] {
        var result: [String: CompareStatus] = [:]
        func add(_ entries: [CompareEntry]) {
            for entry in entries {
                result[entry.path.description] = entry.status
                add(entry.children)
            }
        }
        add(entries)
        return result
    }
}

extension SyncPlan {
    /// "kind side path" lines, for compact assertions.
    var lines: [String] {
        actions.map { action in
            let kind = switch action.kind {
            case .copy: "copy"
            case let .replace(newer): newer ? "replace!" : "replace"
            case .trash: "trash"
            case .deletePermanently: "delete"
            }
            return "\(kind) \(action.side == .left ? "L" : "R") \(action.path)"
        }
    }
}

/// Answers conflicts and failures from scripted lists; "stop" when a list runs out.
actor ScriptedAnswers: ConflictResolver {
    private var failureAnswers: [FailureDecision]
    private(set) var failures: [ItemFailure] = []
    private(set) var conflictCount = 0

    init(failures: [FailureDecision] = []) {
        failureAnswers = failures
    }

    func resolve(_: Conflict) -> ConflictDecision {
        conflictCount += 1
        return ConflictDecision(.stop)
    }

    func resolve(_ failure: ItemFailure) -> FailureDecision {
        failures.append(failure)
        return failureAnswers.isEmpty ? FailureDecision(.stop) : failureAnswers.removeFirst()
    }
}

extension OperationState {
    var isCancelled: Bool {
        if case .cancelled = self {
            return true
        }
        return false
    }

    var isFailed: Bool {
        if case .failed = self {
            return true
        }
        return false
    }

    var skipped: Int? {
        if case let .completed(skipped) = self {
            return skipped
        }
        return nil
    }
}
