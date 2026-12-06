import CArchive
import Core
import Foundation

/// One sequential pass over an archive file with libarchive's read API.
///
/// libarchive can only walk an archive front to back: reaching an entry means reading (or
/// skipping) every entry before it. One reader is one pass; it is used by one task at a time.
/// It is `@unchecked Sendable` because it is handed to an `AsyncThrowingStream(unfolding:)`
/// producer, which the stream never calls concurrently.
final class ArchiveReader: @unchecked Sendable {
    /// What the archive says about one entry.
    struct Header {
        let name: String?
        let fileType: mode_t
        let permissions: mode_t
        let size: Int64?
        let modified: Date?
        let symlinkTarget: String?
        let hardlinkTarget: String?
        let isEncrypted: Bool
    }

    private let archive: OpaquePointer
    private let displayName: String
    private let legacy: ArchiveEntryName.LegacyEncoding

    /// Opens `url`. With `rawSingleFile`, a compressed file that isn't an archive (`.gz`) is read
    /// as one entry.
    init(url: URL, displayName: String, legacy: ArchiveEntryName.LegacyEncoding, rawSingleFile: Bool) throws {
        guard let archive = archive_read_new() else {
            throw ArchiveError.unreadable(name: displayName, reason: "out of memory")
        }
        self.archive = archive
        self.displayName = displayName
        self.legacy = legacy
        archive_read_support_filter_all(archive)
        if rawSingleFile {
            archive_read_support_format_raw(archive)
        } else {
            archive_read_support_format_all(archive)
        }
        let status = url.withUnsafeFileSystemRepresentation { path in
            archive_read_open_filename(archive, path, 64 * 1024)
        }
        // No `archive_read_free` here: once every property is set, a throwing init still runs
        // `deinit`, which frees it.
        guard status == DP_ARCHIVE_OK else { throw lastError() }
    }

    deinit {
        archive_read_free(archive)
    }

    /// The next entry's header, or `nil` at the end of the archive.
    func next() throws -> Header? {
        var entry: OpaquePointer?
        let status = archive_read_next_header(archive, &entry)
        if status == DP_ARCHIVE_EOF {
            return nil
        }
        // ARCHIVE_WARN still gives a usable header (e.g. an unknown extended attribute).
        guard status >= DP_ARCHIVE_WARN, let entry else { throw lastError() }
        return Header(
            name: ArchiveEntryName.decode(
                utf8: archive_entry_pathname_utf8(entry), raw: archive_entry_pathname(entry), legacy: legacy
            ),
            fileType: archive_entry_filetype(entry),
            permissions: archive_entry_perm(entry),
            size: archive_entry_size_is_set(entry) != 0 ? archive_entry_size(entry) : nil,
            modified: archive_entry_mtime_is_set(entry) != 0
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry))) : nil,
            symlinkTarget: ArchiveEntryName.decode(
                utf8: archive_entry_symlink_utf8(entry), raw: archive_entry_symlink(entry), legacy: legacy
            ),
            hardlinkTarget: ArchiveEntryName.decode(
                utf8: archive_entry_hardlink_utf8(entry), raw: archive_entry_hardlink(entry), legacy: legacy
            ),
            isEncrypted: archive_entry_is_encrypted(entry) != 0
        )
    }

    /// Reads up to `maxCount` bytes of the current entry; empty at its end.
    func readData(maxCount: Int) throws -> Data {
        var data = Data(count: maxCount)
        let count = data.withUnsafeMutableBytes { buffer in
            archive_read_data(archive, buffer.baseAddress, maxCount)
        }
        guard count >= 0 else { throw lastError() }
        data.count = count
        return data
    }

    /// Skips the current entry's data without decompressing it where the format allows.
    func skipData() throws {
        guard archive_read_data_skip(archive) >= DP_ARCHIVE_WARN else { throw lastError() }
    }

    private func lastError() -> ArchiveError {
        let reason = archive_error_string(archive).map { String(cString: $0) }
            ?? String(localized: "unknown error", bundle: .module)
        // libarchive's own wording for encrypted entries it can't decrypt without a passphrase.
        if reason.localizedCaseInsensitiveContains("encrypt") || reason.localizedCaseInsensitiveContains("passphrase") {
            return .encrypted(name: displayName)
        }
        return .unreadable(name: displayName, reason: reason)
    }
}
