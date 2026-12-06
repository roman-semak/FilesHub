import CArchive
import Core
import Foundation
import VFS

/// ``ArchiveEncoder`` on libarchive's write API. libarchive's output goes to an in-memory buffer
/// (through a C write callback) that each call drains and returns; the operation engine writes
/// those bytes through the destination provider's ``FileWriter``.
final class LibArchiveEncoder: ArchiveEncoder {
    /// Collects what libarchive writes. A class so a stable pointer to it can be handed to C.
    private final class Output {
        var data = Data()
    }

    private let archive: OpaquePointer
    private let output = Output()
    private var isFinished = false

    init(format: ArchiveFormat) throws {
        guard let archive = archive_write_new() else { throw ArchiveError.writeFailed(reason: "out of memory") }
        self.archive = archive
        switch format {
        case .zip:
            archive_write_set_format_zip(archive)
        case .tarGzip:
            // pax keeps long and non-ASCII names as UTF-8; "restricted" stays readable by old tars.
            archive_write_set_format_pax_restricted(archive)
            archive_write_add_filter_gzip(archive)
        }
        // No padding of the last block: the file ends where the archive ends.
        archive_write_set_bytes_in_last_block(archive, 1)
        // A C callback can't capture context, so the buffer travels as the `client_data` pointer.
        // `passUnretained` is safe: `output` lives as long as `self`, and `deinit` closes the archive.
        let context = Unmanaged.passUnretained(output).toOpaque()
        let status = archive_write_open(archive, context, nil, { _, context, buffer, length in
            guard let context, let buffer else { return -1 }
            let output = Unmanaged<Output>.fromOpaque(context).takeUnretainedValue()
            output.data.append(buffer.assumingMemoryBound(to: UInt8.self), count: length)
            return length
        }, nil)
        // `deinit` frees the archive if this throws (all properties are set by now).
        guard status == DP_ARCHIVE_OK else { throw Self.error(archive) }
    }

    deinit {
        // Also closes an unfinished archive; its bytes are dropped with `output`.
        archive_write_free(archive)
    }

    func begin(_ header: ArchiveEntryHeader) throws -> Data {
        guard let entry = archive_entry_new() else { throw ArchiveError.writeFailed(reason: "out of memory") }
        defer { archive_entry_free(entry) }
        let isFolder = header.kind == .directory
        archive_entry_set_pathname_utf8(entry, isFolder ? header.path + "/" : header.path)
        switch header.kind {
        case .directory:
            archive_entry_set_filetype(entry, UInt32(DP_AE_IFDIR))
            archive_entry_set_size(entry, 0)
        case .symlink:
            archive_entry_set_filetype(entry, UInt32(DP_AE_IFLNK))
            archive_entry_set_symlink_utf8(entry, header.symlinkTarget ?? "")
            archive_entry_set_size(entry, 0)
        case .file, .other:
            archive_entry_set_filetype(entry, UInt32(DP_AE_IFREG))
            archive_entry_set_size(entry, header.size)
        }
        archive_entry_set_perm(entry, mode_t(header.permissions ?? (isFolder ? 0o755 : 0o644)))
        if let modified = header.modified {
            let seconds = modified.timeIntervalSince1970.rounded(.down)
            archive_entry_set_mtime(entry, time_t(seconds), Int((modified.timeIntervalSince1970 - seconds) * 1e9))
        }
        try check(archive_write_header(archive, entry))
        return drain()
    }

    func append(_ data: Data) throws -> Data {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { buffer in
                archive_write_data(archive, buffer.baseAddress?.advanced(by: offset), data.count - offset)
            }
            guard written > 0 else { throw Self.error(archive) }
            offset += written
        }
        return drain()
    }

    func finish() throws -> Data {
        guard !isFinished else { throw ArchiveError.writeFailed(reason: "already finished") }
        isFinished = true
        try check(archive_write_close(archive))
        return drain()
    }

    private func drain() -> Data {
        defer { output.data = Data() }
        return output.data
    }

    private func check(_ status: Int32) throws {
        guard status >= DP_ARCHIVE_WARN else { throw Self.error(archive) }
    }

    private static func error(_ archive: OpaquePointer) -> ArchiveError {
        .writeFailed(reason: archive_error_string(archive).map { String(cString: $0) } ?? "unknown error")
    }
}
