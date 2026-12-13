import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// A cancelled read stream just ends, as if the file were over. Nothing read that way may be
/// published over a good file.
struct RemoteEditorCancelTests {
    private let server = InMemoryProvider(id: ProviderID("server"))
    private let disk = InMemoryProvider(id: ProviderID("disk"))
    private let changes = ManualChanges()

    private func text(at path: VFSPath, on provider: InMemoryProvider) async throws -> String {
        try await String(bytes: provider.readAll(path), encoding: .utf8) ?? ""
    }

    private func waitFor(_ condition: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try await !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func aCancelledCopyKeepsTheDestination() async throws {
        let source = try VFSPath("/new.txt")
        let destination = try VFSPath("/old.txt")
        try await disk.writeAll(source, data: Data("new".utf8))
        try await server.writeAll(destination, data: Data("old".utf8))
        let gate = FaultGate()
        let held = FaultyProvider(base: disk, faults: [Fault(.readChunk, effect: .hold(gate))])
        let server = server
        let copy = Task {
            try await RemoteEditor.copy(source, from: held, to: destination, on: server, modified: nil, overwrite: true)
        }
        try await waitFor { await held.callCount(.readChunk) == 1 }
        copy.cancel()
        await #expect(throws: (any Error).self) { try await copy.value }
        await gate.open()
        #expect(try await text(at: destination, on: server) == "old")
    }

    private struct HeldUpload {
        let editor: RemoteEditor
        let session: RemoteEditSession
        let remoteFile: VFSPath
    }

    /// Opens `notes.txt`, saves it and holds the upload while it reads the copy.
    private func startHeldUpload(gate: FaultGate) async throws -> HeldUpload {
        let remoteFile = try VFSPath("/notes.txt")
        try await server.writeAll(remoteFile, data: Data("v1".utf8))
        let held = FaultyProvider(base: disk, faults: [Fault(.readChunk, times: 1, effect: .hold(gate))])
        let editor = try RemoteEditor(
            local: held, root: VFSPath("/Edit"), debounce: .milliseconds(20), changes: changes.source
        )
        let session = try await editor.open(server.stat(remoteFile), on: server)
        try await disk.writeAll(session.localPath, data: Data("version two".utf8), options: .init(overwrite: true))
        changes.touch(session.localPath)
        try await waitFor { await held.callCount(.readChunk) == 1 }
        return HeldUpload(editor: editor, session: session, remoteFile: remoteFile)
    }

    @Test func aSecondSaveDuringAnUploadDoesNotCutItOff() async throws {
        let gate = FaultGate()
        let upload = try await startHeldUpload(gate: gate)
        changes.touch(upload.session.localPath)
        try await Task.sleep(for: .milliseconds(60))
        await gate.open()
        try await waitFor { await upload.editor.hasUnuploadedChanges(upload.session.id) == false }
        try await waitFor { try await text(at: upload.remoteFile, on: server) == "version two" }
    }

    /// "Upload and Quit" while the upload is already running.
    @Test func flushingDuringAnUploadDoesNotCutItOff() async throws {
        let gate = FaultGate()
        let upload = try await startHeldUpload(gate: gate)
        let flush = Task { await upload.editor.flush(upload.session.id) }
        try await Task.sleep(for: .milliseconds(60))
        await gate.open()
        await flush.value
        #expect(try await text(at: upload.remoteFile, on: server) == "version two")
        #expect(await !upload.editor.hasUnuploadedChanges(upload.session.id))
    }
}
