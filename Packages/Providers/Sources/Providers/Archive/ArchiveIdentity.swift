import Connections
import Core
import CryptoKit
import Foundation

/// The Keychain key under which a remembered archive password is kept.
///
/// An archive has no id of its own, so it is identified by where it is (provider and path), its
/// size and its modification date, hashed with SHA-256. The key holds only that hash: nothing in it
/// reveals the path, and the password is never part of any key. When the archive changes (new size
/// or date) its old password is simply not found any more, and the user is asked again.
enum ArchiveIdentity {
    /// The key for `item` on `provider`, or `nil` when the item has no size or date to identify it
    /// by (the password is then never remembered).
    static func secretKey(provider: ProviderID, item: FileItem) -> SecretKey? {
        guard let size = item.size, let modified = item.modified else { return nil }
        // NUL separators keep "a" + "bc" apart from "ab" + "c".
        let identity = [
            provider.rawValue, item.path.string, String(size), String(Int64(modified.timeIntervalSince1970)),
        ].joined(separator: "\u{0}")
        let digest = Array(SHA256.hash(data: Data(identity.utf8)))
        // `SecretKey` is keyed by a UUID; the first 16 bytes of the digest make a stable one.
        // `UUID(uuid:)` takes a tuple of 16 bytes, hence the spelled-out indices.
        let uuid = UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
        ))
        return SecretKey(profileID: uuid, kind: .archivePassword)
    }
}
