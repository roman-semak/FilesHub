import Connections
import Core
import Foundation
import VFS

/// A read-only file system over an archive (zip, tar and its compressed forms, 7z, rar, a single
/// `.gz`…), through the system libarchive (ADR 0015).
///
/// - The archive's entries are indexed once, when it is opened; listing and `stat` answer from
///   that index without touching the file.
/// - Reading decompresses from the start of the archive up to the entry (libarchive reads
///   sequentially). Byte ranges skip what comes before them. Small files are cached after the
///   first read.
/// - Nothing can be changed: write, move, delete and makeDirectory throw ``VFSError/unsupported(_:)``.
/// - An encrypted zip is unlocked when it is opened (``ArchiveUnlocker``); every read then uses
///   that password, which lives as long as the provider.
public struct ArchiveProvider: FileSystemProvider {
    public let id: ProviderID
    /// Reads honour ranges (by skipping); nothing else is supported.
    public let capabilities: ProviderCapabilities = [.randomAccess]

    /// Names of entries that were not shown because their path was unsafe (`../`, absolute).
    public var rejectedEntryNames: [String] {
        index.rejectedNames
    }

    private let file: ArchiveFile
    private let index: ArchiveIndex
    private let legacy: ArchiveEntryName.LegacyEncoding
    private let rawSingleFile: Bool
    private let cache: ArchiveDataCache
    private let password: ArchivePassword?
    private let batchSize: Int
    private let chunkSize: Int

    init(
        file: ArchiveFile,
        index: ArchiveIndex,
        legacy: ArchiveEntryName.LegacyEncoding,
        rawSingleFile: Bool,
        password: ArchivePassword? = nil,
        batchSize: Int = 500,
        chunkSize: Int = 256 * 1024
    ) {
        self.password = password
        id = ProviderID("archive-\(UUID().uuidString.prefix(8))")
        self.file = file
        self.index = index
        self.legacy = legacy
        self.rawSingleFile = rawSingleFile
        cache = ArchiveDataCache()
        self.batchSize = max(1, batchSize)
        self.chunkSize = max(1, chunkSize)
    }

    /// Opens the archive at a local `url` (tests, and archives on the local disk).
    /// - Parameter displayName: the archive's name for messages; defaults to the file name.
    public static func open(
        url: URL,
        displayName: String? = nil,
        batchSize: Int = 500
    ) async throws -> ArchiveProvider {
        let name = displayName ?? url.lastPathComponent
        return try await open(.local(url, displayName: name), batchSize: batchSize)
    }

    /// Opens `file`. If it has encrypted entries that a password can decrypt and an `unlocker` is
    /// given, the password is found (and checked) now; `identity` is where it may be remembered.
    static func open(
        _ file: ArchiveFile,
        legacy: ArchiveEntryName.LegacyEncoding = .forPreferredLanguages,
        batchSize: Int = 500,
        unlocker: ArchiveUnlocker? = nil,
        identity: SecretKey? = nil
    ) async throws -> ArchiveProvider {
        let raw = Self.isSingleCompressedFile(file.displayName)
        let index = try ArchiveIndex.build(
            url: file.url, displayName: file.displayName, legacy: legacy, rawSingleFile: raw
        )
        var password: ArchivePassword?
        if let unlocker, let probe = index.passwordProbe, index.supportsPasswords {
            password = try await unlocker.unlock(name: file.displayName, identity: identity) { candidate in
                try EntrySource.checkPassword(candidate, entry: probe.ordinal, of: file, legacy: legacy)
            }
        }
        return ArchiveProvider(
            file: file, index: index, legacy: legacy, rawSingleFile: raw, password: password, batchSize: batchSize
        )
    }

    /// `notes.txt.gz` is one compressed file; `x.tar.gz` is an archive.
    static func isSingleCompressedFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard let ext = [".gz", ".bz2", ".xz"].first(where: { lower.hasSuffix($0) }) else { return false }
        return !lower.dropLast(ext.count).hasSuffix(".tar")
    }

    // MARK: FileSystemProvider

    public func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        let index = index
        let batchSize = batchSize
        return AsyncThrowingStream { continuation in
            guard let node = index.node(path) else {
                continuation.finish(throwing: VFSError.notFound(path))
                return
            }
            guard node.item.kind == .directory else {
                continuation.finish(throwing: VFSError.notADirectory(path))
                return
            }
            let items = (index.children[path] ?? []).compactMap { index.node($0)?.item }
            for start in stride(from: 0, to: items.count, by: batchSize) {
                continuation.yield(Array(items[start ..< min(start + batchSize, items.count)]))
            }
            continuation.finish()
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        guard let node = index.node(path) else { throw VFSError.notFound(path) }
        return node.item
    }

    public func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        let node: ArchiveIndex.Node
        do {
            node = try readableNode(path)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        if let cached = cache.data(for: path) {
            return Self.stream(of: cached, range: range, chunkSize: chunkSize)
        }
        let source = EntrySource(
            file: file, ordinal: node.ordinal ?? 0, path: path, range: range,
            legacy: legacy, rawSingleFile: rawSingleFile, chunkSize: chunkSize,
            cache: (node.item.size ?? .max) <= Int64(cache.maxEntrySize) ? cache : nil,
            password: node.isEncrypted ? password : nil
        )
        // `unfolding` asks for the next chunk only when the reader wants it: a slow consumer
        // (an upload) holds decompression back instead of buffering the whole file in memory.
        return AsyncThrowingStream(unfolding: { try await source.next() })
    }

    public func write(_: VFSPath, options _: WriteOptions) async throws -> any FileWriter {
        throw VFSError.unsupported(String(localized: "write", bundle: .module))
    }

    public func move(_: VFSPath, to _: VFSPath) async throws {
        throw VFSError.unsupported(String(localized: "move", bundle: .module))
    }

    public func delete(_: VFSPath, recursive _: Bool) async throws {
        throw VFSError.unsupported(String(localized: "delete", bundle: .module))
    }

    public func makeDirectory(_: VFSPath) async throws {
        throw VFSError.unsupported(String(localized: "new folder", bundle: .module))
    }

    public func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }

    // MARK: Helpers

    private func readableNode(_ path: VFSPath) throws -> ArchiveIndex.Node {
        guard let node = index.node(path) else { throw VFSError.notFound(path) }
        guard node.item.kind != .directory else { throw VFSError.isADirectory(path) }
        if node.isEncrypted, password == nil {
            let error: ArchiveError = index.supportsPasswords
                ? .encrypted(name: path.name) : .unsupportedEncryption(name: path.name)
            throw VFSError.underlying(path: path, error: error)
        }
        guard node.ordinal != nil else { throw VFSError.notFound(path) }
        return node
    }

    private static func stream(
        of data: Data,
        range: Range<Int64>?,
        chunkSize: Int
    ) -> AsyncThrowingStream<Data, Error> {
        let lower = Int(clamping: range?.lowerBound ?? 0)
        let upper = Int(clamping: min(range?.upperBound ?? Int64(data.count), Int64(data.count)))
        return AsyncThrowingStream { continuation in
            var start = min(lower, upper)
            while start < upper {
                let end = min(start + chunkSize, upper)
                continuation.yield(data.subdata(in: start ..< end))
                start = end
            }
            continuation.finish()
        }
    }
}
