import Foundation
import Testing
@testable import Providers

struct PrivateKeyFileTests {
    private let temp: TempDirectory

    init() throws {
        temp = try TempDirectory()
    }

    @Test func unencryptedEd25519() throws {
        defer { temp.remove() }
        let file = try PrivateKeyFile(path: KeyGen.make("ed25519", in: temp.url))
        #expect(file.header == .init(keyType: "ssh-ed25519", cipher: "none"))
        _ = try file.privateKey(passphrase: nil)
    }

    @Test func encryptedEd25519NeedsTheRightPassphrase() throws {
        defer { temp.remove() }
        let file = try PrivateKeyFile(path: KeyGen.make("ed25519", passphrase: "right one", in: temp.url))
        #expect(file.header.isEncrypted)
        #expect(throws: PrivateKeyFile.PassphraseError.self) { try file.privateKey(passphrase: nil) }
        #expect(throws: PrivateKeyFile.PassphraseError.self) { try file.privateKey(passphrase: "wrong") }
        _ = try file.privateKey(passphrase: "right one")
    }

    @Test func rsaKeys() throws {
        defer { temp.remove() }
        let plain = try PrivateKeyFile(path: KeyGen.make("rsa", bits: 2048, in: temp.url))
        #expect(plain.header.keyType == "ssh-rsa")
        _ = try plain.privateKey(passphrase: nil)
        let encrypted = try PrivateKeyFile(path: KeyGen.make("rsa", bits: 2048, passphrase: "pw", in: temp.url))
        _ = try encrypted.privateKey(passphrase: "pw")
    }

    @Test func unsupportedKeysAreReportedClearly() throws {
        defer { temp.remove() }
        let ecdsa = try KeyGen.make("ecdsa", in: temp.url)
        #expect(throws: RemoteError.self) { try PrivateKeyFile(path: ecdsa) }
        let pem = try KeyGen.make("rsa", bits: 2048, format: "PEM", in: temp.url)
        #expect(throws: RemoteError.self) { try PrivateKeyFile(path: pem) }
        #expect(throws: RemoteError.self) { try PrivateKeyFile(path: temp.url.appending(path: "missing").path) }
        #expect(PrivateKeyFile.header(of: "garbage") == nil)
    }
}
