import Core
import Foundation
import VFS

/// A file system implemented by a JavaScript plugin (ADR 0019). Every method is one or more calls
/// into the plugin's ``PluginRuntime``; the results are validated before anything is reported.
///
/// What it supports follows what the script implements: `list`, `stat` and ranged `read` always;
/// `write` (as an upload session), `makeDirectory`, `move` and `delete` only when present. There is
/// no Trash and no watching. Before every changing call the host checks what it can itself (the
/// destination doesn't exist, the parent is a folder, a folder is empty), so a careless script
/// can't overwrite or delete more than the engine asked for.
public struct JSFileSystemProvider: FileSystemProvider {
    public let id: ProviderID
    public let capabilities: ProviderCapabilities
    let runtime: PluginRuntime
    let providerID: String
    let limits: PluginLimits

    /// Creates the file system `providerID` of the plugin running in `runtime`.
    /// - Parameter capabilities: what the script implements (``PluginRuntime/capabilities(ofProvider:)``).
    public init(runtime: PluginRuntime, providerID: String, capabilities: ProviderCapabilities, limits: PluginLimits) {
        id = ProviderID("plugin:\(runtime.plugin.id)/\(providerID)")
        self.capabilities = capabilities
        self.runtime = runtime
        self.providerID = providerID
        self.limits = limits
    }

    /// Calls the script, turning its failures into ``VFSError``s about `path`.
    func call(_ method: String, _ arguments: [PluginValue], path: VFSPath) async throws -> PluginValue {
        do {
            return try await runtime.callProvider(providerID, method, arguments)
        } catch {
            throw JSProviderError.map(error, path: path)
        }
    }

    public func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await listPages(path) { continuation.yield($0) }
                    continuation.finish()
                } catch let error as JSProviderError {
                    continuation.finish(throwing: VFSError.underlying(path: path, error: error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Calls `list` page by page (following the script's `cursor`) and hands each page on.
    private func listPages(_ path: VFSPath, _ yield: ([FileItem]) -> Void) async throws {
        var cursor = PluginValue.null
        var seen = Set<VFSPath>()
        var pages = 0
        repeat {
            try Task.checkCancellation()
            let value = try await call("list", [.string(path.string), cursor], path: path)
            let page = try JSProviderDecoding.page(value, limit: limits.maxPageItems)
            var items: [FileItem] = []
            items.reserveCapacity(page.entries.count)
            for entry in page.entries {
                let item = try JSProviderDecoding.child(entry, in: path)
                // Two entries with one name would make every operation on that name ambiguous.
                guard seen.insert(item.path).inserted else {
                    throw VFSError.underlying(path: path, error: JSProviderError.invalidResponse("duplicate name"))
                }
                items.append(item)
            }
            guard seen.count <= limits.maxListItems else {
                throw VFSError.underlying(path: path, error: JSProviderError.invalidResponse("too many entries"))
            }
            if !items.isEmpty {
                yield(items)
            }
            pages += 1
            guard pages <= limits.maxListItems else {
                throw VFSError.underlying(path: path, error: JSProviderError.invalidResponse("too many pages"))
            }
            cursor = page.cursor.map(PluginValue.string) ?? .null
        } while !cursor.isNull
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        let value = try await call("stat", [.string(path.string)], path: path)
        guard !value.isNull else { throw VFSError.notFound(path) }
        do {
            let item = try JSProviderDecoding.item(value, at: path)
            guard !path.isRoot || item.kind == .directory else {
                throw JSProviderError.invalidResponse("the root must be a directory")
            }
            return item
        } catch {
            throw VFSError.underlying(path: path, error: error)
        }
    }

    public func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await readChunks(path, range: range) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Asks for `readChunkSize` bytes at a time until a short (or empty) chunk or the range's end.
    private func readChunks(_ path: VFSPath, range: Range<Int64>?, _ yield: (Data) -> Void) async throws {
        var offset = range?.lowerBound ?? 0
        let end = range?.upperBound ?? Int64.max
        while offset < end {
            try Task.checkCancellation()
            let length = Int(min(Int64(limits.readChunkSize), end - offset))
            let value = try await call(
                "read",
                [.string(path.string), .number(Double(offset)), .number(Double(length))],
                path: path
            )
            guard let data = value.bytes, data.count <= length else {
                throw VFSError.underlying(
                    path: path, error: JSProviderError.invalidResponse("read must return at most the bytes asked for")
                )
            }
            if !data.isEmpty {
                yield(data)
            }
            guard data.count == length else { return }
            offset += Int64(data.count)
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try require(.write, "write")
        if let existing = try await existing(path) {
            guard existing.kind != .directory else { throw VFSError.isADirectory(path) }
            guard options.overwrite else { throw VFSError.alreadyExists(path) }
        }
        var settings: [String: PluginValue] = ["overwrite": .bool(options.overwrite)]
        settings["expectedSize"] = options.expectedSize.map { .number(Double($0)) }
        settings["modified"] = options.modified.map { .number(($0.timeIntervalSince1970 * 1000).rounded()) }
        let value = try await call("openWrite", [.string(path.string), .object(settings)], path: path)
        guard let token = value.string, !token.isEmpty, token.utf8.count <= 1024 else {
            throw VFSError.underlying(
                path: path,
                error: JSProviderError.invalidResponse("openWrite must return a string")
            )
        }
        return JSFileWriter(provider: self, path: path, token: token)
    }

    public func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}
