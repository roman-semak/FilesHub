import Core
import Foundation
import VFS

/// Wraps another provider and makes chosen calls fail or hang. The operation engine's tests use it
/// to check "error mid-way" and "cancellation mid-way" (CLAUDE.md → Operations).
///
/// ```swift
/// let faulty = FaultyProvider(base: memory, faults: [Fault(.writeChunk, after: 3)])
/// // the 4th written chunk throws; everything else goes to `memory`
/// ```
public struct FaultyProvider: FileSystemProvider {
    /// The wrapped provider.
    public let base: any FileSystemProvider
    private let ledger: FaultLedger
    private let hidden: ProviderCapabilities
    private let abortsWhenCancelled: Bool

    public var id: ProviderID {
        base.id
    }

    public var capabilities: ProviderCapabilities {
        base.capabilities.subtracting(hidden)
    }

    /// Wraps `base`. Faults are checked in order; the first one that triggers wins.
    /// `hiding` removes capabilities, e.g. to act like a server without a Trash.
    /// With `abortsWhenCancelled`, every call made from a cancelled task throws, as requests to a
    /// network server do.
    public init(
        base: any FileSystemProvider,
        faults: [Fault] = [],
        hiding: ProviderCapabilities = [],
        abortsWhenCancelled: Bool = false
    ) {
        self.base = base
        self.abortsWhenCancelled = abortsWhenCancelled
        ledger = FaultLedger(faults)
        hidden = hiding
    }

    /// How many calls of a kind went through, including failed ones.
    public func callCount(_ operation: Fault.Operation) async -> Int {
        await ledger.callCount(operation)
    }

    func intercept(_ operation: Fault.Operation, _ path: VFSPath) async throws {
        if abortsWhenCancelled {
            try Task.checkCancellation()
        }
        try await ledger.record(operation, path: path)?.apply()
    }

    public func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        relay { continuation in
            try await intercept(.list, path)
            for try await batch in base.list(path) {
                continuation.yield(batch)
            }
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        try await intercept(.stat, path)
        return try await base.stat(path)
    }

    public func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        relay { continuation in
            for try await chunk in base.read(path, range: range) {
                try await intercept(.readChunk, path)
                continuation.yield(chunk)
            }
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try await intercept(.write, path)
        return try await FaultyWriter(base: base.write(path, options: options), path: path, provider: self)
    }

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        try await intercept(.move, from)
        try await base.move(from, to: to)
        // Not `intercept`: a cancel that arrives now doesn't undo a move that happened.
        try await ledger.record(.moveReply, path: from)?.apply()
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        try await intercept(.delete, path)
        try await base.delete(path, recursive: recursive)
    }

    public func makeDirectory(_ path: VFSPath) async throws {
        try await intercept(.makeDirectory, path)
        try await base.makeDirectory(path)
    }

    public func watch(_ path: VFSPath) -> AsyncStream<ChangeEvent>? {
        base.watch(path)
    }

    /// Runs `body` in a task feeding a new stream; stopping iteration cancels the task.
    private func relay<Element: Sendable>(
        _ body: @escaping @Sendable (AsyncThrowingStream<Element, Error>.Continuation) async throws -> Void
    ) -> AsyncThrowingStream<Element, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension FaultyProvider: TrashingProvider {
    public func trash(_ path: VFSPath) async throws -> VFSPath? {
        try await intercept(.trash, path)
        guard let trasher = base as? any TrashingProvider else { throw VFSError.unsupported("trash") }
        return try await trasher.trash(path)
    }
}

extension FaultyProvider: NativeCopyingProvider {
    public func copy(
        _ from: VFSPath,
        to: VFSPath,
        options: WriteOptions,
        progress: @Sendable (Int64) -> Void
    ) async throws {
        try await intercept(.copy, from)
        guard let copier = base as? any NativeCopyingProvider else { throw VFSError.unsupported("copy") }
        try await copier.copy(from, to: to, options: options, progress: progress)
    }
}

/// Passes chunks to the real writer, failing where a fault says so.
private struct FaultyWriter: FileWriter {
    let base: any FileWriter
    let path: VFSPath
    let provider: FaultyProvider

    func write(_ data: Data) async throws {
        try await provider.intercept(.writeChunk, path)
        try await base.write(data)
    }

    func commit() async throws {
        try await provider.intercept(.commit, path)
        try await base.commit()
    }

    func abort() async {
        await base.abort()
    }
}
