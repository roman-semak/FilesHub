import Core
import Foundation
import VFS

/// Produces one entry's data chunk by chunk for ``ArchiveProvider/read(_:range:)``.
///
/// `@unchecked Sendable`: its mutable state is only touched by `next()`, and
/// `AsyncThrowingStream(unfolding:)` never runs two `next()` calls at once.
final class EntrySource: @unchecked Sendable {
    private let file: ArchiveFile
    private let ordinal: Int
    private let path: VFSPath
    private let legacy: ArchiveEntryName.LegacyEncoding
    private let rawSingleFile: Bool
    private let chunkSize: Int
    private let cache: ArchiveDataCache?
    private let password: ArchivePassword?
    private var reader: ArchiveReader?
    /// Bytes of the entry read so far.
    private var position: Int64 = 0
    private let lower: Int64
    private let upper: Int64
    private var collected: Data?
    private var isDone = false

    init(
        file: ArchiveFile, ordinal: Int, path: VFSPath, range: Range<Int64>?,
        legacy: ArchiveEntryName.LegacyEncoding, rawSingleFile: Bool, chunkSize: Int, cache: ArchiveDataCache?,
        password: ArchivePassword? = nil
    ) {
        self.password = password
        self.file = file
        self.ordinal = ordinal
        self.path = path
        self.legacy = legacy
        self.rawSingleFile = rawSingleFile
        self.chunkSize = chunkSize
        lower = range?.lowerBound ?? 0
        upper = range?.upperBound ?? .max
        // Only a whole-file read can fill the cache.
        self.cache = range == nil ? cache : nil
        collected = self.cache == nil ? nil : Data()
    }

    /// The next chunk, or `nil` at the end of the entry (or of the range).
    func next() async throws -> Data? {
        guard !isDone else { return nil }
        do {
            let reader = try openedReader()
            while position < upper {
                try Task.checkCancellation()
                let chunk = try reader.readData(maxCount: chunkSize)
                guard !chunk.isEmpty else { break }
                let start = position
                position += Int64(chunk.count)
                collected?.append(chunk)
                // Skip what lies before the range; trim what lies after it.
                let from = Int(max(0, lower - start))
                let to = Int(min(Int64(chunk.count), upper - start))
                if from < to {
                    return from == 0 && to == chunk.count ? chunk : chunk.subdata(in: from ..< to)
                }
            }
            finish()
            return nil
        } catch let error as ArchiveError {
            isDone = true
            throw VFSError.underlying(path: path, error: error)
        }
    }

    private func finish() {
        isDone = true
        reader = nil
        if let collected {
            cache?.store(collected, for: path)
        }
    }

    /// Opens the archive and walks to the entry on first use.
    private func openedReader() throws -> ArchiveReader {
        if let reader {
            return reader
        }
        let reader = try Self.reader(
            at: ordinal, of: file, legacy: legacy, rawSingleFile: rawSingleFile, password: password
        )
        self.reader = reader
        return reader
    }

    /// A reader positioned at the data of entry `ordinal`.
    private static func reader(
        at ordinal: Int, of file: ArchiveFile, legacy: ArchiveEntryName.LegacyEncoding,
        rawSingleFile: Bool, password: ArchivePassword?
    ) throws -> ArchiveReader {
        let reader = try ArchiveReader(
            url: file.url, displayName: file.displayName, legacy: legacy, rawSingleFile: rawSingleFile,
            password: password
        )
        for _ in 0 ..< ordinal {
            try Task.checkCancellation()
            guard try reader.next() != nil else { throw ArchiveError.changedOnDisk(name: file.displayName) }
            try reader.skipData()
        }
        guard let header = try reader.next() else { throw ArchiveError.changedOnDisk(name: file.displayName) }
        if header.isEncrypted, password == nil {
            throw ArchiveError.encrypted(name: file.displayName)
        }
        return reader
    }

    /// Checks `password` by decrypting entry `ordinal`, up to `limit` bytes: all of a small entry,
    /// so its checksum is verified too. Throws ``ArchiveError/wrongPassword(name:)`` if it's wrong.
    static func checkPassword(
        _ password: ArchivePassword, entry ordinal: Int, of file: ArchiveFile,
        legacy: ArchiveEntryName.LegacyEncoding, limit: Int = 1 << 20
    ) throws {
        let reader = try reader(at: ordinal, of: file, legacy: legacy, rawSingleFile: false, password: password)
        var total = 0
        while total < limit {
            try Task.checkCancellation()
            let chunk = try reader.readData(maxCount: 64 * 1024)
            guard !chunk.isEmpty else { return }
            total += chunk.count
        }
    }
}
