import Core
import Foundation
import VFS

/// A complete in-memory ``FileSystemProvider``. It's the reference implementation for the
/// contract suite and a fast fake for Operations/UI tests. Never use it in the app.
///
/// It is an `actor`: all mutable state is isolated, so concurrent calls from many tasks are safe
/// without locks. Protocol members that are not `async` (`list`, `read`, `watch`) are
/// `nonisolated`. They return a stream at once and hop onto the actor inside a `Task`.
public actor InMemoryProvider: FileSystemProvider {
    enum Node {
        case directory(created: Date)
        case file(Data, modified: Date)
    }

    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [
        .readWrite, .randomAccess, .trash, .nativeCopy, .annotations,
    ]

    private let batchSize: Int
    let chunkSize: Int
    var nodes: [VFSPath: Node] = [.root: .directory(created: .now)]
    /// Notes set with ``annotate(_:with:)`` (see ``AnnotatingProvider``).
    var notes: [VFSPath: ItemAnnotation] = [:]

    /// - Parameters:
    ///   - batchSize: items per `list` batch. Keep it small in tests to exercise batching.
    ///   - chunkSize: bytes per `read` chunk.
    public init(id: ProviderID = ProviderID("memory"), batchSize: Int = 100, chunkSize: Int = 64 * 1024) {
        self.id = id
        self.batchSize = max(1, batchSize)
        self.chunkSize = max(1, chunkSize)
    }

    // MARK: FileSystemProvider

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let items = try await self.children(of: path)
                    for start in stride(from: 0, to: items.count, by: self.batchSize) {
                        try Task.checkCancellation()
                        continuation.yield(Array(items[start ..< min(start + self.batchSize, items.count)]))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // The consumer stopped iterating (e.g. the pane navigated away), so stop producing.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func stat(_ path: VFSPath) throws -> FileItem {
        guard let node = nodes[path] else { throw VFSError.notFound(path) }
        return Self.item(path, node)
    }

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let data = try await self.fileData(path)
                    let lower = Int(clamping: range?.lowerBound ?? 0)
                    let upper = Int(clamping: range?.upperBound ?? Int64(data.count))
                    let slice = data[min(lower, data.count) ..< min(max(lower, upper), data.count)]
                    var offset = slice.startIndex
                    while offset < slice.endIndex {
                        try Task.checkCancellation()
                        let end = min(offset + self.chunkSize, slice.endIndex)
                        continuation.yield(Data(slice[offset ..< end]))
                        offset = end
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) throws -> any FileWriter {
        try checkCanCreateFile(at: path, overwrite: options.overwrite)
        return InMemoryWriter(provider: self, path: path, options: options)
    }

    public func move(_ from: VFSPath, to: VFSPath) throws {
        guard !from.isRoot, nodes[from] != nil else { throw VFSError.notFound(from) }
        guard nodes[to] == nil else { throw VFSError.alreadyExists(to) }
        guard !to.hasPrefix(from) else { throw VFSError.cannotMoveIntoItself(from) }
        try requireDirectory(parentOf: to)
        relocate(from, to: to)
    }

    /// Moves `from` and everything under it to `to`, without checks.
    func relocate(_ from: VFSPath, to: VFSPath) {
        for (path, node) in nodes where path.hasPrefix(from) {
            let suffix = path.components.dropFirst(from.components.count)
            nodes[path] = nil
            nodes[VFSPath(rebasing: suffix, onto: to)] = node
        }
    }

    public func delete(_ path: VFSPath, recursive: Bool) throws {
        guard !path.isRoot else { throw VFSError.unsupported("delete /") }
        guard let node = nodes[path] else { throw VFSError.notFound(path) }
        if case .directory = node, !recursive, nodes.keys.contains(where: { $0.parent == path }) {
            throw VFSError.directoryNotEmpty(path)
        }
        for key in nodes.keys where key.hasPrefix(path) {
            nodes[key] = nil
        }
    }

    public func makeDirectory(_ path: VFSPath) throws {
        guard nodes[path] == nil else { throw VFSError.alreadyExists(path) }
        try requireDirectory(parentOf: path)
        nodes[path] = .directory(created: .now)
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }

    // MARK: Internals

    func commit(_ data: Data, to path: VFSPath, options: WriteOptions) throws {
        // Check again at commit time: something may have appeared at `path` since `write` was called.
        try checkCanCreateFile(at: path, overwrite: options.overwrite)
        nodes[path] = .file(data, modified: options.modified ?? .now)
    }

    func checkCanCreateFile(at path: VFSPath, overwrite: Bool) throws {
        try requireDirectory(parentOf: path)
        switch nodes[path] {
        case .none: break
        case .directory: throw VFSError.isADirectory(path)
        case .file: if !overwrite {
                throw VFSError.alreadyExists(path)
            }
        }
    }

    func requireDirectory(parentOf path: VFSPath) throws {
        guard let parent = path.parent else { throw VFSError.alreadyExists(path) }
        switch nodes[parent] {
        case .none: throw VFSError.notFound(parent)
        case .file: throw VFSError.notADirectory(parent)
        case .directory: break
        }
    }

    private func children(of path: VFSPath) throws -> [FileItem] {
        switch nodes[path] {
        case .none: throw VFSError.notFound(path)
        case .file: throw VFSError.notADirectory(path)
        case .directory: break
        }
        // O(total nodes) per listing: fine for tests, never for a real provider.
        return nodes.filter { $0.key.parent == path }.map { Self.item($0.key, $0.value) }
    }

    func fileData(_ path: VFSPath) throws -> Data {
        switch nodes[path] {
        case .none: throw VFSError.notFound(path)
        case .directory: throw VFSError.isADirectory(path)
        case let .file(data, _): data
        }
    }

    static func item(_ path: VFSPath, _ node: Node) -> FileItem {
        switch node {
        case let .directory(created):
            FileItem(path: path, kind: .directory, created: created)
        case let .file(data, modified):
            FileItem(path: path, kind: .file, size: Int64(data.count), modified: modified)
        }
    }
}

/// Buffers chunks in memory and publishes them on `commit()`.
private actor InMemoryWriter: FileWriter {
    private let provider: InMemoryProvider
    private let path: VFSPath
    private let options: WriteOptions
    private var buffer = Data()
    private var isClosed = false

    init(provider: InMemoryProvider, path: VFSPath, options: WriteOptions) {
        self.provider = provider
        self.path = path
        self.options = options
    }

    func write(_ data: Data) throws {
        guard !isClosed else { throw VFSError.writerClosed }
        buffer.append(data)
    }

    func commit() async throws {
        guard !isClosed else { throw VFSError.writerClosed }
        isClosed = true
        try await provider.commit(buffer, to: path, options: options)
        buffer = Data()
    }

    func abort() {
        isClosed = true
        buffer = Data()
    }
}

extension VFSPath {
    /// Joins already-validated components onto `base`. Used only for moves inside this provider.
    init(rebasing suffix: ArraySlice<String>, onto base: VFSPath) {
        var path = base
        for component in suffix {
            // These components came from existing valid paths, so `appending` cannot throw here.
            if let next = try? path.appending(component) {
                path = next
            }
        }
        self = path
    }
}
