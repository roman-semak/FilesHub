import Core
import Foundation

public extension FileSystemProvider {
    /// Collects every batch of ``list(_:)`` into one array. Use it for small directories and in
    /// tests. Panes should consume the stream batch by batch instead.
    func listAll(_ path: VFSPath) async throws -> [FileItem] {
        var items: [FileItem] = []
        for try await batch in list(path) {
            items.append(contentsOf: batch)
        }
        return items
    }

    /// Reads the whole file (or `range`) into memory. Only for small files and tests.
    func readAll(_ path: VFSPath, range: Range<Int64>? = nil) async throws -> Data {
        var data = Data()
        for try await chunk in read(path, range: range) {
            data.append(chunk)
        }
        return data
    }

    /// Writes `data` in one go and commits. If anything fails, the writer is aborted.
    func writeAll(_ path: VFSPath, data: Data, options: WriteOptions = .init()) async throws {
        let writer = try await write(path, options: options)
        do {
            try await writer.write(data)
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
    }
}
