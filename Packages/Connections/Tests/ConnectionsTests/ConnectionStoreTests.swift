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
        try await store.save(ConnectionProfile(name: "p", kind: .sftp, host: "h", user: "u", auth: .password))
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(!text.lowercased().contains("secret"))
        #expect(!text.lowercased().contains("passphrase\""))
        #expect(text.contains("\"version\" : 1"))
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
}
