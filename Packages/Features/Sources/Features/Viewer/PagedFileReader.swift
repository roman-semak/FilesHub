import Core
import Foundation
import VFS

/// Reads a large file piece by piece, so the viewer never holds the whole file in memory.
///
/// Bytes are fetched in pages of ``pageSize`` with ranged reads and the last few pages are cached,
/// so scrolling back and forth over a page boundary doesn't hit the disk or the server again.
/// Providers without ranged reads (``ProviderCapabilities/randomAccess`` off) stream from the start
/// and skip to the page: slower, but still never more than one page in memory.
public actor PagedFileReader {
    /// The file.
    public nonisolated let path: VFSPath
    /// File size in bytes, as it was when the reader was made.
    public nonisolated let size: Int64
    /// Bytes per page.
    public nonisolated let pageSize: Int
    private let provider: any FileSystemProvider
    private let maxCachedPages: Int
    private var cache: [Int64: Data] = [:]
    private var recent: [Int64] = []

    /// - Parameters:
    ///   - pageSize: bytes per read, 1 MB by default.
    ///   - maxCachedPages: how many pages to keep.
    public init(
        provider: any FileSystemProvider,
        path: VFSPath,
        size: Int64,
        pageSize: Int = 1024 * 1024,
        maxCachedPages: Int = 4
    ) {
        self.provider = provider
        self.path = path
        self.size = size
        self.pageSize = max(1, pageSize)
        self.maxCachedPages = max(1, maxCachedPages)
    }

    /// The bytes in `range`, clamped to the file. Reads only the pages it needs.
    public func bytes(in range: Range<Int64>) async throws -> Data {
        let lower = max(0, range.lowerBound)
        let upper = min(size, range.upperBound)
        guard lower < upper else { return Data() }
        let pageLength = Int64(pageSize)
        var result = Data()
        var page = lower / pageLength
        while page * pageLength < upper {
            try Task.checkCancellation()
            let data = try await self.page(page)
            let pageStart = page * pageLength
            let from = Int(max(lower, pageStart) - pageStart)
            let to = Int(min(upper, pageStart + Int64(data.count)) - pageStart)
            if from < to {
                result.append(data.bytes(from, to))
            }
            if data.count < pageSize {
                break // the file is shorter than its size said
            }
            page += 1
        }
        return result
    }

    /// Page `index` (0-based), from the cache or the provider.
    func page(_ index: Int64) async throws -> Data {
        if let cached = cache[index] {
            touch(index)
            return cached
        }
        let start = index * Int64(pageSize)
        let range = start ..< min(size, start + Int64(pageSize))
        let data = try await read(range)
        cache[index] = data
        touch(index)
        while recent.count > maxCachedPages {
            cache[recent.removeFirst()] = nil
        }
        return data
    }

    private func touch(_ index: Int64) {
        recent.removeAll { $0 == index }
        recent.append(index)
    }

    private func read(_ range: Range<Int64>) async throws -> Data {
        if provider.capabilities.contains(.randomAccess) {
            return try await provider.readAll(path, range: range)
        }
        var data = Data()
        var offset: Int64 = 0
        // Leaving the loop early cancels the stream, so the rest of the file isn't downloaded.
        for try await chunk in provider.read(path, range: nil) {
            let chunkEnd = offset + Int64(chunk.count)
            if chunkEnd > range.lowerBound {
                let from = Int(max(0, range.lowerBound - offset))
                let to = Int(min(Int64(chunk.count), range.upperBound - offset))
                data.append(chunk.bytes(from, to))
            }
            offset = chunkEnd
            if offset >= range.upperBound {
                break
            }
        }
        return data
    }
}

extension Data {
    /// Bytes `from ..< to` counted from the start of this value. `Data` slices keep their parent's
    /// indices, so `self[0]` isn't always the first byte.
    func bytes(_ from: Int, _ to: Int) -> Data {
        Data(self[(startIndex + from) ..< (startIndex + to)])
    }
}
