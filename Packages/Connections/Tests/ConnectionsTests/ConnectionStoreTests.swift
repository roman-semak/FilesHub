import ConnectionsTestSupport
import Foundation
import Testing
@testable import Connections

struct ConnectionStoreTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "dp-connections-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private var fileURL: URL {
        folder.appending(path: "nested/connections.json")
    }

    @Test func missingFileMeansNoProfiles() async throws {
        let store = ConnectionStore(fileURL: fileURL)
        #expect(try await store.profiles().isEmpty)
    }

    @Test func saveUpdateRemoveAndReload() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ConnectionStore(fileURL: fileURL)
        var beta = ConnectionProfile(name: "beta", kind: .sftp, host: "b")
        let alpha = ConnectionProfile(name: "Alpha", kind: .ftp, host: "a")
        try await store.save(beta)
        try await store.save(alpha)
        #expect(try await store.profiles().map(\.name) == ["Alpha", "beta"])

        beta.host = "b2"
        try await store.save(beta)
        let reloaded = ConnectionStore(fileURL: fileURL)
        #expect(try await reloaded.profile(id: beta.id)?.host == "b2")
        #expect(try await reloaded.profiles().count == 2)

        try await reloaded.remove(id: alpha.id)
        try await reloaded.remove(id: UUID())
        #expect(try await ConnectionStore(fileURL: fileURL).profiles().map(\.name) == ["beta"])
    }

    @Test func fileNeverContainsSecrets() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ConnectionStore(fileURL: fileURL)
        let secrets = InMemorySecretStore()
        let s3 = ConnectionProfile(name: "p", kind: .s3, host: "", user: "AKIAKEYID", auth: .accessKey)
        let drive = ConnectionProfile(name: "d", kind: .googleDrive, host: "", auth: .oauth)
        try await secrets.setSecret("s3-secret-value", for: SecretKey(profileID: s3.id, kind: .secretAccessKey))
        try await secrets.setSecret("refresh-token-value", for: SecretKey(profileID: drive.id, kind: .oauthToken))
        try await store.save(ConnectionProfile(name: "p", kind: .sftp, host: "h", user: "u", auth: .password))
        try await store.save(s3)
        try await store.save(drive)
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(!text.lowercased().contains("secret"))
        #expect(!text.lowercased().contains("token"))
        #expect(!text.lowercased().contains("passphrase\""))
        #expect(text.contains("\"version\" : 2"))
    }

    @Test func corruptFileIsAnErrorNotAnEmptyList() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("{not json".utf8).write(to: fileURL)
        let store = ConnectionStore(fileURL: fileURL)
        await #expect(throws: ConnectionsError.self) { try await store.profiles() }
        // A failed load must not let a save wipe the user's (corrupt but maybe recoverable) file.
        await #expect(throws: ConnectionsError.self) {
            try await store.save(ConnectionProfile(name: "x", kind: .ftp, host: "h"))
        }
        #expect(try Data(contentsOf: fileURL) == Data("{not json".utf8))
    }

    @Test func newerVersionIsRefused() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(#"{"version": 99, "profiles": []}"#.utf8).write(to: fileURL)
        await #expect(throws: ConnectionsError.self) { try await ConnectionStore(fileURL: fileURL).profiles() }
    }

    @Test func versionOneFileIsReadAndUpgradedWithABackup() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        // Exactly what M3 wrote.
        let original = Data(#"""
        {
          "profiles" : [
            {
              "auth" : { "privateKey" : { "path" : "~/.ssh/id_ed25519" } },
              "host" : "example.com",
              "id" : "6F1C6B1E-0000-4000-8000-000000000001",
              "kind" : "sftp",
              "name" : "Prod",
              "port" : 2222,
              "user" : "roman"
            },
            {
              "auth" : { "password" : {} },
              "host" : "ftp.example.com",
              "id" : "6F1C6B1E-0000-4000-8000-000000000002",
              "kind" : "ftps-implicit",
              "name" : "Files",
              "startPath" : "/www"
            }
          ],
          "version" : 1
        }
        """#.utf8)
        try original.write(to: fileURL)

        let store = ConnectionStore(fileURL: fileURL)
        let profiles = try await store.profiles()
        #expect(profiles.map(\.name) == ["Files", "Prod"])
        #expect(profiles[1].auth == .privateKey(path: "~/.ssh/id_ed25519"))
        #expect(profiles[1].port == 2222)
        #expect(profiles[0].kind == .ftpsImplicit)
        #expect(profiles[0].startPath == "/www")
        #expect(profiles.allSatisfy { $0.endpoint == nil && !$0.pathStyle && $0.share == nil })
        // Reading alone changes nothing on disk.
        #expect(try Data(contentsOf: fileURL) == original)

        try await store.save(ConnectionProfile(name: "NAS", kind: .smb, host: "nas", share: "Public"))
        let backup = store.backupURL(ofVersion: 1)
        #expect(backup.lastPathComponent == "connections.v1.json")
        #expect(try Data(contentsOf: backup) == original)
        #expect(try String(contentsOf: fileURL, encoding: .utf8).contains("\"version\" : 2"))
        let reloaded = try await ConnectionStore(fileURL: fileURL).profiles()
        #expect(reloaded.map(\.name) == ["Files", "NAS", "Prod"])
        #expect(reloaded.first { $0.kind == .smb }?.share == "Public")

        // Later saves leave the backup alone.
        try await store.remove(id: reloaded[1].id)
        #expect(try Data(contentsOf: backup) == original)
    }

    @Test func freshStoreWritesNoBackup() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ConnectionStore(fileURL: fileURL)
        try await store.save(ConnectionProfile(name: "x", kind: .webdav, host: "h"))
        let names = try FileManager.default.contentsOfDirectory(atPath: fileURL.deletingLastPathComponent().path)
        #expect(names == ["connections.json"])
    }
}
