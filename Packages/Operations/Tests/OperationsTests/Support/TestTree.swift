import Core
import Foundation
import Operations
import Testing
import VFS

/// Builds and inspects small file trees. Paths ending in "/" are folders; others are files with
/// the given text.
enum TestTree {
    static func make(_ entries: [String: String], in provider: any FileSystemProvider) async throws {
        for (path, content) in entries.sorted(by: { $0.key < $1.key }) {
            let vfsPath = try VFSPath(path.hasSuffix("/") ? String(path.dropLast()) : path)
            try await makeParents(of: vfsPath, in: provider)
            if path.hasSuffix("/") {
                if await (try? provider.stat(vfsPath)) == nil {
                    try await provider.makeDirectory(vfsPath)
                }
            } else {
                try await provider.writeAll(vfsPath, data: Data(content.utf8), options: .init(overwrite: true))
            }
        }
    }

    private static func makeParents(of path: VFSPath, in provider: any FileSystemProvider) async throws {
        var current = VFSPath.root
        for component in path.components.dropLast() {
            current = try current.appending(component)
            if await (try? provider.stat(current)) == nil {
                try await provider.makeDirectory(current)
            }
        }
    }

    /// Everything under `root`, as `make` takes it, with paths relative to `root` ("a.txt", "dir/").
    static func snapshot(_ root: VFSPath, in provider: any FileSystemProvider) async throws -> [String: String] {
        var result: [String: String] = [:]
        for item in try await provider.listAll(root) {
            let relative = item.path.components.dropFirst(root.components.count).joined(separator: "/")
            if item.kind == .directory {
                result[relative + "/"] = ""
                for (child, content) in try await snapshot(item.path, in: provider) {
                    result[relative + "/" + child] = content
                }
            } else {
                result[relative] = try await String(bytes: provider.readAll(item.path), encoding: .utf8) ?? "<binary>"
            }
        }
        return result
    }

    /// Waits until `condition` holds (polling), so tests can cancel "mid-way" deterministically.
    static func wait(
        timeout: Duration = .seconds(5),
        until condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("condition not met in time")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}

/// What a test run produced: the result, the files at the destination, and what was asked.
struct RunOutcome {
    var result: OperationResult
    var files: [String: String]
    var resolver: ScriptedResolver
}

extension OperationState {
    var isCancelled: Bool {
        if case .cancelled = self {
            return true
        }
        return false
    }

    var skippedCount: Int? {
        if case let .completed(skipped) = self {
            return skipped
        }
        return nil
    }
}
