import Foundation
import Testing
@testable import Connections

struct KnownHostsTests {
    // Generated with ssh-keygen: a throwaway ed25519 key, and `ssh-keygen -H` output for
    // "example.com" and "[example.com]:2222".
    private static let keyLine = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDIUH4VyuhPgXMzMDCCEvVKCkmmMY4qCUr/9rWlYcvPT"
    private static let hashed = """
    |1|9tGe1YQxw93aIR7zU0+PsLY90DE=|NpuC1zZECtVTXJPSwmecr0iJQHc= \(keyLine)
    |1|eaF4S9VZ+o1kkhe3/9apstjom3A=|HZ29CX5ykK2MqMNnkiZUPc8pPig= \(keyLine)
    """
    private let key = HostKey(openSSH: Self.keyLine)
    private let otherKey = HostKey(algorithm: "ssh-ed25519", data: Data(repeating: 7, count: 51))

    @Test func fingerprintMatchesSSHKeygen() throws {
        let key = try #require(key)
        #expect(key.fingerprint == "SHA256:hUePMG+jkoB7q/jSpeW3mJR5m/GqzzTVJ+2xVP8BAWQ")
        #expect(HostKey(openSSH: key.openSSHString) == key)
        #expect(HostKey(openSSH: "ssh-ed25519 not-base64!") == nil)
    }

    @Test func hashedEntriesMatchHostAndPort() throws {
        let key = try #require(key)
        let files = [KnownHosts(text: Self.hashed)]
        #expect(KnownHosts.status(of: key, host: "example.com", port: 22, in: files) == .trusted)
        #expect(KnownHosts.status(of: key, host: "example.com", port: 2222, in: files) == .trusted)
        #expect(KnownHosts.status(of: key, host: "example.com", port: 2200, in: files) == .unknown)
        #expect(KnownHosts.status(of: key, host: "example.org", port: 22, in: files) == .unknown)
    }

    @Test func changedKeyReportsPreviousFingerprint() throws {
        let key = try #require(key)
        let files = [KnownHosts(text: Self.hashed)]
        #expect(KnownHosts.status(of: otherKey, host: "example.com", port: 22, in: files)
            == .changed(previousFingerprint: key.fingerprint))
    }

    @Test func plainPatternsCommentsAndMarkers() throws {
        let key = try #require(key)
        let text = """
        # comment
        git.example.com,10.0.0.1 \(Self.keyLine) comment here
        *.internal,!secret.internal \(Self.keyLine)
        @cert-authority *.ca.example \(Self.keyLine)
        @revoked bad.example \(Self.keyLine)
        garbage line
        """
        let files = [KnownHosts(text: text)]
        #expect(KnownHosts.status(of: key, host: "10.0.0.1", port: 22, in: files) == .trusted)
        #expect(KnownHosts.status(of: key, host: "a.internal", port: 22, in: files) == .trusted)
        #expect(KnownHosts.status(of: key, host: "secret.internal", port: 22, in: files) == .unknown)
        #expect(KnownHosts.status(of: key, host: "x.ca.example", port: 22, in: files) == .unknown)
        #expect(KnownHosts.status(of: key, host: "bad.example", port: 22, in: files) == .revoked)
    }

    @Test func matchInAnyFileWins() throws {
        let key = try #require(key)
        let stale = KnownHosts(text: "host.example \(otherKey.openSSHString)")
        let fresh = KnownHosts(text: "host.example \(Self.keyLine)")
        #expect(KnownHosts.status(of: key, host: "host.example", port: 22, in: [stale, fresh]) == .trusted)
    }

    @Test func trustedStoreSavesAndReplacesOnlyOwnEntries() async throws {
        let key = try #require(key)
        let folder = FileManager.default.temporaryDirectory.appending(path: "dp-kh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let system = folder.appending(path: "system_known_hosts")
        let systemText = "other.example \(Self.keyLine)\n"
        try systemText.write(to: system, atomically: true, encoding: .utf8)
        let own = folder.appending(path: "app/known_hosts")
        let store = TrustedHostKeyStore(fileURL: own, systemFiles: [system])

        #expect(await store.status(of: key, host: "other.example", port: 22) == .trusted)
        #expect(await store.status(of: otherKey, host: "srv", port: 2022) == .unknown)
        try await store.trust(otherKey, host: "srv", port: 2022)
        try await store.trust(otherKey, host: "keep", port: 22)
        #expect(await store.status(of: otherKey, host: "srv", port: 2022) == .trusted)
        #expect(await store
            .status(of: key, host: "srv", port: 2022) == .changed(previousFingerprint: otherKey.fingerprint))

        try await store.trust(key, host: "srv", port: 2022)
        #expect(await store.status(of: key, host: "srv", port: 2022) == .trusted)
        let saved = try String(contentsOf: own, encoding: .utf8)
        #expect(saved.components(separatedBy: "[srv]:2022").count == 2)
        #expect(saved.contains("keep "))
        #expect(try String(contentsOf: system, encoding: .utf8) == systemText)
    }
}
