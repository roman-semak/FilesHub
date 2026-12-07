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
    private let hasPassword: Bool
    /// Whether the entry whose header was read last is encrypted (errors in its data then most
    /// likely mean a wrong password).
    private var isInEncryptedEntry = false

    /// Opens `url`. With `rawSingleFile`, a compressed file that isn't an archive (`.gz`) is read
    /// as one entry. `password` decrypts encrypted zip entries.
    init(
        url: URL,
        displayName: String,
        legacy: ArchiveEntryName.LegacyEncoding,
        rawSingleFile: Bool,
        password: ArchivePassword? = nil
    ) throws {
        guard let archive = archive_read_new() else {
            throw ArchiveError.unreadable(name: displayName, reason: "out of memory")
        }
        self.archive = archive
        self.displayName = displayName
        self.legacy = legacy
        hasPassword = password != nil
        archive_read_support_filter_all(archive)
        if rawSingleFile {
            archive_read_support_format_raw(archive)
        } else {
            archive_read_support_format_all(archive)
        }
        // libarchive copies the string (and wipes its copy in `archive_read_free`), so the
        // pointer only has to live for this call.
        _ = password?.withCString { archive_read_add_passphrase(archive, $0) }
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
        isInEncryptedEntry = archive_entry_is_encrypted(entry) != 0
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
            isEncrypted: isInEncryptedEntry
        )
    }

    /// Whether the archive is a zip, the only format whose encryption libarchive can decrypt.
    /// Meaningful once a header has been read.
    var supportsPasswords: Bool {
        archive_format(archive) & DP_ARCHIVE_FORMAT_BASE_MASK == DP_ARCHIVE_FORMAT_ZIP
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
        return Self.classify(reason, name: displayName, hasPassword: hasPassword, inEncryptedEntry: isInEncryptedEntry)
    }

    /// Turns libarchive's message into an error. libarchive has no error codes for these cases,
    /// only its wording: "Passphrase required for this entry", "Incorrect passphrase", and
    /// "The archive header is encrypted, but currently not supported" (7z, rar).
    static func classify(_ reason: String, name: String, hasPassword: Bool, inEncryptedEntry: Bool) -> ArchiveError {
        let lower = reason.lowercased()
        if lower.contains("passphrase") {
            return hasPassword ? .wrongPassword(name: name) : .encrypted(name: name)
        }
        if lower.contains("encrypt") {
            return .unsupportedEncryption(name: name)
        }
        // ZipCrypto checks a password against one byte, so 1 wrong password in 256 gets through;
        // the data then fails its checksum (the CRC, or AES's authentication code).
        if hasPassword, inEncryptedEntry, lower.contains("crc") || lower.contains("authentication") {
            return .wrongPassword(name: name)
        }
        return .unreadable(name: name, reason: reason)
    }
}
