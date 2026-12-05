import Core
import Foundation
import os
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// Change notifications the test sends by hand (the in-memory provider can't watch).
final class ManualChanges: Sendable {
    private let continuations = OSAllocatedUnfairLock(initialState: [VFSPath: AsyncStream<Void>.Continuation]())

    var source: RemoteEditor.ChangeSource {
        { folder in
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            self.continuations.withLock { $0[folder] = continuation }
            return stream
        }
    }

    /// "Something changed in the folder of the file at `path`."
    func touch(_ path: VFSPath) {
        guard let folder = path.parent else { return }
        _ = continuations.withLock { $0[folder]?.yield() }
    }
}

struct RemoteEditorTests {
    let server = InMemoryProvider(id: ProviderID("server"))
    let disk = InMemoryProvider(id: ProviderID("disk"))
    let changes = ManualChanges()
    let root: VFSPath
    let remoteFile: VFSPath

    init() async throws {
        root = try VFSPath("/Caches/app.dualpane/Edit")
        remoteFile = try VFSPath("/srv/notes.txt")
        try await server.makeDirectory(VFSPath("/srv"))
        try await put("v1", at: remoteFile, on: server)
    }

    private func makeEditor(remote _: (any FileSystemProvider)? = nil) -> RemoteEditor {
        RemoteEditor(local: disk, root: root, debounce: .milliseconds(20), changes: changes.source)
    }

    private func put(_ text: String, at path: VFSPath, on provider: any FileSystemProvider) async throws {
        let writer = try await provider.write(path, options: WriteOptions(overwrite: true))
        try await writer.write(Data(text.utf8))
        try await writer.commit()
    }

    private func text(at path: VFSPath, on provider: any FileSystemProvider) async throws -> String {
        try await String(bytes: provider.readAll(path), encoding: .utf8) ?? ""
    }

    /// Waits until the session's state matches, or fails after 5 s.
    private func waitFor(
        _ editor: RemoteEditor, _ id: UUID, _ matches: (RemoteEditSession.State) -> Bool
    ) async throws -> RemoteEditSession.State {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if let state = await editor.sessions.first(where: { $0.id == id })?.state, matches(state) {
                return state
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("timed out")
        return .failed("timeout")
    }

    private func edit(_ session: RemoteEditSession, to text: String) async throws {
        try await put(text, at: session.localPath, on: disk)
        changes.touch(session.localPath)
    }

    @Test func openDownloadsACopyIntoItsOwnFolder() async throws {
        let editor = makeEditor()
        let session = try await editor.open(server.stat(remoteFile), on: server)
        #expect(session.localPath.name == "notes.txt")
        #expect(session.localPath.parent?.parent == root)
        #expect(try await text(at: session.localPath, on: disk) == "v1")
        #expect(session.state == .synced(lastUpload: nil))
    }

    @Test func openingTheSameFileAgainReturnsTheSession() async throws {
        let editor = makeEditor()
        let first = try await editor.open(server.stat(remoteFile), on: server)
        let second = try await editor.open(server.stat(remoteFile), on: server)
        #expect(first.id == second.id)
        #expect(await editor.sessions.count == 1)
    }

    @Test func savingUploads() async throws {
        let editor = makeEditor()
        let session = try await editor.open(server.stat(remoteFile), on: server)
        try await edit(session, to: "version two")
        _ = try await waitFor(editor, session.id) {
            if case .synced(.some) = $0 {
                true
            } else {
                false
            }
        }
        #expect(try await text(at: remoteFile, on: server) == "version two")

        // A second save goes up as well: the server version we just wrote isn't a "conflict".
        try await edit(session, to: "version three!")
        let deadline = ContinuousClock.now + .seconds(5)
        while try await text(at: remoteFile, on: server) != "version three!", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await text(at: remoteFile, on: server) == "version three!")
        #expect(await editor.sessions.first?.state != .conflict(serverModified: nil))
    }

    @Test func serverChangeMeanwhileAsksInsteadOfOverwriting() async throws {
        let editor = makeEditor()
        let session = try await editor.open(server.stat(remoteFile), on: server)
        try await put("someone else's longer version", at: remoteFile, on: server)
        try await edit(session, to: "mine")
        _ = try await waitFor(editor, session.id) {
            if case .conflict = $0 {
                true
            } else {
                false
            }
        }
        #expect(try await text(at: remoteFile, on: server) == "someone else's longer version")

        // More saves don't upload while the conflict is open.
        try await edit(session, to: "mine again")
        try await Task.sleep(for: .milliseconds(80))
        #expect(try await text(at: remoteFile, on: server) == "someone else's longer version")

        await editor.resolve(session.id, .overwriteServer)
        #expect(try await text(at: remoteFile, on: server) == "mine again")
        #expect(await editor.sessions.first?.state != nil)
        if case .synced = await editor.sessions.first?.state {} else {
            Issue.record("not synced")
        }
    }

    @Test func usingTheServerVersionReplacesTheCopy() async throws {
        let editor = makeEditor()
        let session = try await editor.open(server.stat(remoteFile), on: server)
        try await put("theirs, newer", at: remoteFile, on: server)
        try await edit(session, to: "mine")
        _ = try await waitFor(editor, session.id) {
            if case .conflict = $0 {
                true
            } else {
                false
            }
        }
        await editor.resolve(session.id, .useServerVersion)
        #expect(try await text(at: session.localPath, on: disk) == "theirs, newer")
        #expect(await editor.sessions.first?.state == .synced(lastUpload: nil))
        #expect(await !editor.hasUnuploadedChanges(session.id))
    }

    @Test func failedUploadIsReportedAndRetrySucceeds() async throws {
        let flaky = FaultyProvider(
            base: server, faults: [Fault(.commit, times: 1, effect: .fail(.unsupported("network down")))]
        )
        let editor = makeEditor()
        let session = try await editor.open(flaky.stat(remoteFile), on: flaky)
        try await edit(session, to: "v2")
        _ = try await waitFor(editor, session.id) {
            if case .failed = $0 {
                true
            } else {
                false
            }
        }
        #expect(try await text(at: remoteFile, on: server) == "v1")
        #expect(await editor.hasUnuploadedChanges(session.id))

        await editor.uploadIfChanged(session.id)
        #expect(try await text(at: remoteFile, on: server) == "v2")
        #expect(await !editor.hasUnuploadedChanges(session.id))
    }

    @Test func stopDeletesTheCopy() async throws {
        let editor = makeEditor()
        let session = try await editor.open(server.stat(remoteFile), on: server)
        try await put("unsaved", at: session.localPath, on: disk)
        #expect(await editor.hasUnuploadedChanges(session.id))
        await editor.stop(session.id)
        #expect(await editor.sessions.isEmpty)
        #expect(try await disk.listAll(root).isEmpty)
        #expect(try await text(at: remoteFile, on: server) == "v1")
    }

    @Test func leftoversOfAnEarlierRunGoToTheTrashNotAway() async throws {
        let editor = makeEditor()
        let session = try await editor.open(server.stat(remoteFile), on: server)
        let leftover = try root.appending("old-session")
        try await disk.makeDirectory(leftover)
        try await put("edits that never reached the server", at: leftover.appending("a.txt"), on: disk)

        await editor.trashLeftovers()
        let remaining = try await disk.listAll(root).map(\.name)
        #expect(remaining == [session.id.uuidString])
        let trash = try await disk.listAll(VFSPath("/.Trash")).map(\.name)
        #expect(trash.contains("old-session"))
    }
}

extension RemoteEditorTests {
    @Test func flushUploadsWithoutWaitingForTheDebounce() async throws {
        let editor = RemoteEditor(local: disk, root: root, debounce: .seconds(60), changes: changes.source)
        let session = try await editor.open(server.stat(remoteFile), on: server)
        try await put("saved just before quitting", at: session.localPath, on: disk)
        changes.touch(session.localPath)
        await editor.flush(session.id)
        #expect(try await text(at: remoteFile, on: server) == "saved just before quitting")
        #expect(await !editor.hasUnuploadedChanges(session.id))
    }
}
