import Core
import Foundation
import Providers
import Testing
import UI
import VFS

/// Remote editing on the real disk: the copy is watched through FSEvents (LocalProvider), and a
/// save the way editors do it (write a new file, rename it over the old one) reaches the "server".
/// The server here is a second folder on the local disk, so no network is needed.
@MainActor
struct RemoteEditEndToEndTests {
    private let base = FileManager.default.temporaryDirectory
        .appending(path: "dp-remote-edit-\(UUID().uuidString)")

    private func waitForServer(_ file: URL, toContain text: String) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            if let data = try? Data(contentsOf: file), String(bytes: data, encoding: .utf8) == text {
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("the server never got \"\(text)\"")
    }

    @Test func savesInAnEditorAreUploaded() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let serverFolder = base.appending(path: "server")
        try FileManager.default.createDirectory(at: serverFolder, withIntermediateDirectories: true)
        let serverFile = serverFolder.appending(path: "notes.txt")
        try Data("v1".utf8).write(to: serverFile)

        var opened: [URL] = []
        let disk = LocalProvider()
        let model = try RemoteEditsModel(local: disk, cacheFolder: VFSPath(base.appending(path: "cache").path)) {
            opened.append($0)
        }
        let server = LocalProvider()
        try await model.edit(server.stat(VFSPath(serverFile.path)), on: server)
        let copy = try #require(opened.first)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "v1")

        // Give the watcher a moment to start before the first save.
        try await Task.sleep(for: .milliseconds(300))
        try Data("saved once".utf8).write(to: copy, options: .atomic)
        try await waitForServer(serverFile, toContain: "saved once")

        try Data("saved twice".utf8).write(to: copy, options: .atomic)
        try await waitForServer(serverFile, toContain: "saved twice")

        // Only the destination changed on the server: no temp files were left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: serverFolder.path) == ["notes.txt"])
    }
}
