import Core
import Foundation
import VFS
import VFSTestSupport
@testable import UI

/// Wraps ``InMemoryProvider``, adding per-path listing delays and a watch stream that tests drive by hand.
struct ScriptedProvider: FileSystemProvider {
    let base: InMemoryProvider
    let listDelays: [VFSPath: Duration]
    /// Pause before each batch, to simulate a provider that streams over time.
    let batchDelay: Duration?
    let watchers = WatchHub()

    init(batchSize: Int = 100, listDelays: [VFSPath: Duration] = [:], batchDelay: Duration? = nil) {
        base = InMemoryProvider(batchSize: batchSize)
        self.listDelays = listDelays
        self.batchDelay = batchDelay
    }

    var id: ProviderID {
        base.id
    }

    var capabilities: ProviderCapabilities {
        base.capabilities.union(.watch)
    }

    func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        let delay = listDelays[path]
        let batchDelay = batchDelay
        guard delay != nil || batchDelay != nil else { return base.list(path) }
        let base = base
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let delay {
                        try await Task.sleep(for: delay)
                    }
                    for try await batch in base.list(path) {
                        if let batchDelay {
                            try await Task.sleep(for: batchDelay)
                        }
                        continuation.yield(batch)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func stat(_ path: VFSPath) async throws -> FileItem {
        try await base.stat(path)
    }

    func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        base.read(path, range: range)
    }

    func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try await base.write(path, options: options)
    }

    func move(_ from: VFSPath, to: VFSPath) async throws {
        try await base.move(from, to: to)
    }

    func delete(_ path: VFSPath, recursive: Bool) async throws {
        try await base.delete(path, recursive: recursive)
    }

    func makeDirectory(_ path: VFSPath) async throws {
        try await base.makeDirectory(path)
    }

    func watch(_ path: VFSPath) -> AsyncStream<ChangeEvent>? {
        watchers.makeStream(for: path)
    }

    // MARK: Test helpers

    func makeFile(_ path: String, size: Int = 0) async throws {
        try await base.writeAll(VFSPath(path), data: Data(count: size), options: .init(overwrite: true))
    }

    func makeFolder(_ path: String) async throws {
        try await base.makeDirectory(VFSPath(path))
    }
}

extension ScriptedProvider: AnnotatingProvider {
    func annotations(for items: [FileItem]) async -> [VFSPath: ItemAnnotation] {
        await base.annotations(for: items)
    }
}

/// Keeps the continuation of every watch stream so tests can emit events.
/// `@unchecked Sendable`: the dictionary is protected by `lock`.
final class WatchHub: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [VFSPath: AsyncStream<ChangeEvent>.Continuation] = [:]

    func makeStream(for path: VFSPath) -> AsyncStream<ChangeEvent> {
        let (stream, continuation) = AsyncStream<ChangeEvent>.makeStream()
        lock.withLock { continuations[path] = continuation }
        return stream
    }

    func emit(_ event: ChangeEvent, in directory: VFSPath) {
        _ = lock.withLock { continuations[directory]?.yield(event) }
    }
}

extension PaneViewModel {
    /// Waits for the current load (and any refresh it triggers) to finish.
    func settle() async {
        await loadTask?.value
        await republishTask?.value
        await annotationTask?.value
    }

    /// Waits until the watcher has scheduled a flush, then waits for the flush itself.
    func waitForFlush(timeout: Duration = .seconds(2)) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while flushTask == nil {
            guard clock.now < deadline else { throw FlushTimeout() }
            try await Task.sleep(for: .milliseconds(5))
        }
        await flushTask?.value
    }

    var names: [String] {
        snapshot.rows.map(\.name)
    }
}

struct FlushTimeout: Error {}
