import Foundation

/// The password of one open archive, kept in memory while the archive is open.
///
/// The bytes live in a buffer this class allocates itself, so `deinit` can overwrite them with
/// zeros before freeing them. That is as far as Swift lets us go: the `String` the password
/// arrived in (from the text field, through ``SecretAnswer``) is an immutable value whose storage
/// can't be wiped, and freed memory isn't cleared by the runtime. libarchive copies the password
/// when a reader is opened and wipes its copy when the reader is freed.
///
/// `@unchecked Sendable`: the buffer is written only in `init` and read-only afterwards.
/// `description` never shows the password, so it can't end up in a log or an error by accident.
final class ArchivePassword: @unchecked Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    private let bytes: UnsafeMutableBufferPointer<CChar>

    /// Copies `secret` into a buffer that is wiped when this object goes away.
    init(_ secret: String) {
        let utf8 = secret.utf8
        bytes = .allocate(capacity: utf8.count + 1)
        // Copy byte by byte straight from the string's storage: building an intermediate array
        // (`Array(secret.utf8)`) would leave one more copy behind that nobody wipes.
        var index = 0
        for byte in utf8 {
            bytes[index] = CChar(bitPattern: byte)
            index += 1
        }
        bytes[index] = 0
    }

    /// The strings worth trying for a password typed as `secret`: as given, then its NFC and NFD
    /// forms, without duplicates. A zip stores no encoding for its password, so the bytes must
    /// match the archiver's exactly, and macOS tools disagree on composed ("ä") vs decomposed
    /// ("a" + U+0308) text. Legacy code pages (CP437, Windows-1251) are not tried.
    static func forms(of secret: String) -> [String] {
        var result = [secret]
        let normalized = [secret.precomposedStringWithCanonicalMapping, secret.decomposedStringWithCanonicalMapping]
        // Compare UTF-8 bytes: Swift's `==` treats canonically equivalent strings as equal.
        for form in normalized where !result.contains(where: { $0.utf8.elementsEqual(form.utf8) }) {
            result.append(form)
        }
        return result
    }

    deinit {
        // `memset_s`, unlike `memset`, may not be optimised away even though the memory is freed next.
        _ = memset_s(bytes.baseAddress, bytes.count, 0, bytes.count)
        bytes.deallocate()
    }

    /// Calls `body` with the password as a NUL-terminated C string (for `archive_read_add_passphrase`).
    /// The pointer is valid only inside `body`.
    func withCString<Result>(_ body: (UnsafePointer<CChar>) throws -> Result) rethrows -> Result {
        // `baseAddress` is never nil: the buffer always holds at least the terminating NUL.
        guard let base = bytes.baseAddress else { return try body("") }
        return try body(base)
    }

    var description: String {
        "ArchivePassword(redacted)"
    }

    var debugDescription: String {
        description
    }
}
