import Citadel
import Connections
import CryptoKit
import Foundation
import NIOSSH

/// A private key file in OpenSSH format (`-----BEGIN OPENSSH PRIVATE KEY-----`), as `ssh-keygen`
/// writes by default since OpenSSH 7.8. Citadel can sign with ed25519 and RSA keys from it.
struct PrivateKeyFile: Sendable {
    /// What the file header says.
    struct Header: Sendable, Equatable {
        /// `ssh-ed25519`, `ssh-rsa`, `ecdsa-sha2-nistp256`, …
        var keyType: String
        /// `none` for an unencrypted key, else e.g. `aes256-ctr`.
        var cipher: String

        var isEncrypted: Bool {
            cipher != "none"
        }
    }

    let path: String
    let text: String
    let header: Header

    /// Reads and inspects the file. Throws ``RemoteError/unsupportedKey(path:reason:)``.
    init(path: String) throws {
        let text: String
        do {
            text = try String(contentsOfFile: path, encoding: .utf8)
        } catch {
            throw RemoteError.unsupportedKey(path: path, reason: error.localizedDescription)
        }
        try self.init(path: path, text: text)
    }

    init(path: String, text: String) throws {
        self.path = path
        self.text = text
        guard let header = Self.header(of: text) else {
            throw RemoteError.unsupportedKey(
                path: path,
                reason: String(
                    localized: "Not an OpenSSH-format private key. Convert it with: ssh-keygen -p -f <file>",
                    bundle: .module
                )
            )
        }
        guard header.keyType == "ssh-ed25519" || header.keyType == "ssh-rsa" else {
            throw RemoteError.unsupportedKey(
                path: path,
                reason: String(localized: "Key type \(header.keyType) is not supported yet.", bundle: .module)
            )
        }
        self.header = header
    }

    /// Decrypts (if needed) and returns a key NIOSSH can sign with.
    /// A wrong passphrase throws ``PassphraseError/wrongPassphrase``.
    func privateKey(passphrase: String?) throws -> NIOSSHPrivateKey {
        let decryptionKey = passphrase.map { Data($0.utf8) }
        if header.isEncrypted, decryptionKey == nil {
            throw PassphraseError.missing
        }
        do {
            switch header.keyType {
            case "ssh-ed25519":
                return try NIOSSHPrivateKey(ed25519Key: Curve25519.Signing.PrivateKey(
                    sshEd25519: text, decryptionKey: decryptionKey
                ))
            default:
                return try NIOSSHPrivateKey(custom: Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: decryptionKey))
            }
        } catch {
            // Citadel's key errors are internal types; for an encrypted key any failure here
            // almost always means the passphrase was wrong (the check bytes didn't match).
            if header.isEncrypted {
                throw PassphraseError.wrongPassphrase
            }
            throw RemoteError.unsupportedKey(path: path, reason: String(describing: error))
        }
    }

    enum PassphraseError: Error {
        case missing, wrongPassphrase
    }

    /// Parses `openssh-key-v1\0` + string cipher + string kdf + string kdfoptions + uint32 count +
    /// string publickey (whose first field is the key type).
    static func header(of text: String) -> Header? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let begin = lines.firstIndex(of: "-----BEGIN OPENSSH PRIVATE KEY-----"),
              let end = lines.firstIndex(of: "-----END OPENSSH PRIVATE KEY-----"), begin < end,
              let data = Data(base64Encoded: lines[(begin + 1) ..< end].joined())
        else { return nil }
        var reader = ByteReader(bytes: [UInt8](data))
        guard reader.readMagic("openssh-key-v1\0"),
              let cipher = reader.readString(),
              reader.readBlob() != nil, // kdf name
              reader.readBlob() != nil, // kdf options (binary salt + rounds for bcrypt)
              let count = reader.readUInt32(), count >= 1,
              let publicKey = reader.readBlob()
        else { return nil }
        var keyReader = ByteReader(bytes: publicKey)
        guard let keyType = keyReader.readString() else { return nil }
        return Header(keyType: keyType, cipher: cipher)
    }
}

/// Minimal reader for SSH wire format (big-endian uint32 lengths).
private struct ByteReader {
    let bytes: [UInt8]
    var offset = 0

    mutating func readMagic(_ magic: String) -> Bool {
        let expected = Array(magic.utf8)
        guard bytes.count >= offset + expected.count, Array(bytes[offset ..< offset + expected.count]) == expected
        else { return false }
        offset += expected.count
        return true
    }

    mutating func readUInt32() -> UInt32? {
        guard bytes.count >= offset + 4 else { return nil }
        let value = bytes[offset ..< offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        offset += 4
        return value
    }

    mutating func readBlob() -> [UInt8]? {
        guard let length = readUInt32().map(Int.init), bytes.count >= offset + length else { return nil }
        defer { offset += length }
        return Array(bytes[offset ..< offset + length])
    }

    mutating func readString() -> String? {
        readBlob().flatMap { String(bytes: $0, encoding: .utf8) }
    }
}
