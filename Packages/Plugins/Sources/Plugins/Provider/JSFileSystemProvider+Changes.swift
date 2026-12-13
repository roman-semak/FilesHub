import Core
import Foundation
import VFS

/// The changing calls. Each checks first what the host can check itself, so the contract holds
/// even if the script forgets: no move onto an existing item or into itself, no folder over an
/// existing item or in a missing parent, no non-recursive delete of a non-empty folder.
public extension JSFileSystemProvider {
    /// Moves or renames through the script's `move`, after checking the source exists and the
    /// destination doesn't (and isn't inside the source).
    func move(_ from: VFSPath, to: VFSPath) async throws {
        try require(.move, "move")
        guard !to.hasPrefix(from) else { throw VFSError.cannotMoveIntoItself(from) }
        _ = try await stat(from)
        guard try await existing(to) == nil else { throw VFSError.alreadyExists(to) }
        _ = try await call("move", [.string(from.string), .string(to.string)], path: from)
    }

    /// Permanently deletes through the script's `delete` (never used for "Move to Trash"). A
    /// non-recursive delete of a folder is refused here unless the folder is empty.
    func delete(_ path: VFSPath, recursive: Bool) async throws {
        try require(.delete, "delete")
        guard !path.isRoot else { throw VFSError.permissionDenied(path) }
        let item = try await stat(path)
        if item.kind == .directory, !recursive {
            let first = try await call("list", [.string(path.string), .null], path: path)
            let page: (entries: [PluginValue], cursor: String?)
            do {
                page = try JSProviderDecoding.page(first, limit: limits.maxPageItems)
            } catch {
                throw VFSError.underlying(path: path, error: error)
            }
            guard page.entries.isEmpty, page.cursor == nil else { throw VFSError.directoryNotEmpty(path) }
        }
        _ = try await call("delete", [.string(path.string), .bool(recursive)], path: path)
    }

    /// Creates a folder through the script's `makeDirectory`, after checking nothing is at `path`
    /// and the parent is a folder.
    func makeDirectory(_ path: VFSPath) async throws {
        try require(.makeDirectory, "makeDirectory")
        guard try await existing(path) == nil else { throw VFSError.alreadyExists(path) }
        if let parent = path.parent {
            guard try await stat(parent).kind == .directory else { throw VFSError.notADirectory(parent) }
        }
        _ = try await call("makeDirectory", [.string(path.string)], path: path)
    }

    /// Throws ``VFSError/unsupported(_:)`` unless the script implements `capability`.
    internal func require(_ capability: ProviderCapabilities, _ name: String) throws {
        guard capabilities.contains(capability) else { throw VFSError.unsupported(name) }
    }

    /// The item at `path`, `nil` if there is none.
    internal func existing(_ path: VFSPath) async throws -> FileItem? {
        do {
            return try await stat(path)
        } catch VFSError.notFound {
            return nil
        }
    }
}

/// An upload session of a plugin's file system: `openWrite` → `writeChunk`… → `commitWrite`, or
/// `abortWrite`. The script must keep the data invisible under the real name until
/// `commitWrite` (a temporary name, a multipart upload), which the contract suite checks.
actor JSFileWriter: FileWriter {
    private let provider: JSFileSystemProvider
    private let path: VFSPath
    private var token: String?
    private var offset: Int64 = 0

    init(provider: JSFileSystemProvider, path: VFSPath, token: String) {
        self.provider = provider
        self.path = path
        self.token = token
    }

    func write(_ data: Data) async throws {
        guard let token else { throw VFSError.writerClosed }
        let size = provider.limits.writeChunkSize
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: min(size, data.endIndex - start))
            let chunk = Data(data[start ..< end])
            _ = try await provider.call(
                "writeChunk", [.string(token), .bytes(chunk), .number(Double(offset))], path: path
            )
            offset += Int64(chunk.count)
            start = end
        }
    }

    func commit() async throws {
        guard let token else { throw VFSError.writerClosed }
        self.token = nil
        do {
            _ = try await provider.call("commitWrite", [.string(token)], path: path)
        } catch {
            // Whatever the script uploaded must not stay behind.
            await Self.sendAbort(token, provider: provider, path: path)
            throw error
        }
    }

    func abort() async {
        guard let token else { return }
        self.token = nil
        await Self.sendAbort(token, provider: provider, path: path)
    }

    /// Asks the script to throw away the upload. It runs in its own task because the caller is
    /// often a cancelled operation, and a call from a cancelled task would end before it starts.
    private static func sendAbort(_ token: String, provider: JSFileSystemProvider, path: VFSPath) async {
        await Task {
            _ = try? await provider.call("abortWrite", [.string(token)], path: path)
        }.value
    }
}
