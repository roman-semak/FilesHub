import Core
import Foundation
import VFS

/// Reading files and exports.
extension GoogleDriveProvider {
    /// Streams the file (or `range` of it) in ranged chunks; an export is fetched whole, then sliced.
    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.download(path, range: range) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func download(_ path: VFSPath, range: Range<Int64>?, _ chunk: @Sendable (Data) -> Void) async throws {
        let node = try await node(path)
        guard !node.isFolder else { throw VFSError.isADirectory(path) }
        if let export = node.export {
            try await downloadExport(node, export, path, range: range, chunk)
            return
        }
        // Fresh metadata: the size may have changed since the listing (and a shortcut's is unknown).
        let file = try await call(path) { try await $0.file(node.contentID) }
        let size = file.size ?? 0
        let wanted = Self.clamp(range, to: size)
        let chunkSize = Int64(client.tuning.downloadChunkSize)
        var offset = wanted.lowerBound
        while offset < wanted.upperBound {
            try Task.checkCancellation()
            let end = min(offset + chunkSize, wanted.upperBound)
            let data = try await call(path) { try await $0.download(node.contentID, range: offset ..< end) }
            guard !data.isEmpty else {
                throw GoogleDriveFailure.malformed("empty download").vfsError(path)
            }
            chunk(data)
            offset += Int64(data.count)
        }
    }

    /// Exports have no ranges: the whole export is fetched (Drive caps it at 10 MB), then sliced.
    private func downloadExport(
        _ node: DriveNode, _ export: GoogleDriveExport, _ path: VFSPath, range: Range<Int64>?,
        _ chunk: @Sendable (Data) -> Void
    ) async throws {
        let data = try await call(path) { try await $0.export(node.contentID, as: export) }
        let wanted = Self.clamp(range, to: Int64(data.count))
        let chunkSize = Int64(client.tuning.downloadChunkSize)
        for start in stride(from: wanted.lowerBound, to: wanted.upperBound, by: Int(chunkSize)) {
            try Task.checkCancellation()
            chunk(data.subdata(in: Int(start) ..< Int(min(start + chunkSize, wanted.upperBound))))
        }
    }

    private static func clamp(_ range: Range<Int64>?, to size: Int64) -> Range<Int64> {
        range.map { min($0.lowerBound, size) ..< min($0.upperBound, size) } ?? 0 ..< size
    }
}
