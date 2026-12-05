import Connections
import ConnectionsTestSupport
import Core
import Features
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

@MainActor
struct RemoteEditsTests {
    private let disk = InMemoryProvider(id: ProviderID("local"))
    private let server = InMemoryProvider(id: ProviderID("sftp:server"))
    private let profile = ConnectionProfile(name: "s", kind: .sftp, host: "h")
    private let folder = FileManager.default.temporaryDirectory.appending(path: "dp-remoteedits-\(UUID().uuidString)")

    private func waitFor(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while await !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func put(_ text: String, at path: VFSPath, on provider: any FileSystemProvider) async throws {
        let writer = try await provider.write(path, options: WriteOptions(overwrite: true))
        try await writer.write(Data(text.utf8))
        try await writer.commit()
    }

    /// A model whose "open in app" calls are recorded, and the server's `/home/a.txt`.
    struct Fixture {
        let model: RemoteEditsModel
        let opened: Box<[URL]>
        let file: FileItem
    }

    private func makeModel() async throws -> Fixture {
        try await server.makeDirectory(VFSPath("/home"))
        try await put("server text", at: VFSPath("/home/a.txt"), on: server)
        let opened = Box<[URL]>([])
        let model = try RemoteEditsModel(local: disk, cacheFolder: VFSPath("/cache/Edit")) { opened.value.append($0) }
        return try await Fixture(model: model, opened: opened, file: server.stat(VFSPath("/home/a.txt")))
    }

    @Test func editingOpensTheLocalCopyAndListsTheSession() async throws {
        let fixture = try await makeModel()
        let (model, opened, file) = (fixture.model, fixture.opened, fixture.file)
        await model.edit(file, on: server)
        #expect(opened.value.count == 1)
        #expect(opened.value.first?.lastPathComponent == "a.txt")
        try await waitFor { model.sessions.count == 1 }
        #expect(model.sessions.first?.remotePath == file.path)

        // Editing it again reopens the same copy.
        await model.edit(file, on: server)
        #expect(opened.value.count == 2 && opened.value[0] == opened.value[1])
        #expect(model.sessions.count == 1)
    }

    @Test func openFailureIsShown() async throws {
        let fixture = try await makeModel()
        let (model, opened) = (fixture.model, fixture.opened)
        let missing = try FileItem(path: VFSPath("/home/gone.txt"), kind: .file)
        await model.edit(missing, on: server)
        #expect(opened.value.isEmpty)
        #expect(model.openError?.fileName == "gone.txt")
    }

    @Test func conflictIsAskedAndCanBePostponed() async throws {
        let fixture = try await makeModel()
        let (model, file) = (fixture.model, fixture.file)
        await model.edit(file, on: server)
        try await waitFor { model.sessions.count == 1 }
        let session = try #require(model.sessions.first)
        try await put("changed on the server meanwhile", at: file.path, on: server)
        try await put("mine", at: session.localPath, on: disk)
        // The in-memory disk can't watch, so the "save" is reported by hand.
        await model.remoteEditor.uploadIfChanged(session.id)
        try await waitFor { model.pendingConflict != nil }

        model.postpone(session)
        #expect(model.pendingConflict == nil)
        model.showConflict(session)
        #expect(model.pendingConflict?.id == session.id)

        model.resolve(session, .overwriteServer)
        try await waitFor { await (try? server.readAll(file.path)) == Data("mine".utf8) }
        try await waitFor { model.pendingConflict == nil }
    }

    @Test func stoppingWithUnuploadedChangesAsksFirst() async throws {
        let fixture = try await makeModel()
        let (model, file) = (fixture.model, fixture.file)
        await model.edit(file, on: server)
        try await waitFor { model.sessions.count == 1 }
        let session = try #require(model.sessions.first)

        try await put("not uploaded yet", at: session.localPath, on: disk)
        await model.stop(session)
        #expect(model.stopNeedingConfirmation?.id == session.id)
        #expect(model.sessions.count == 1)

        model.stopDiscardingChanges(session)
        try await waitFor { model.sessions.isEmpty }
        #expect(try await disk.listAll(VFSPath("/cache/Edit")).isEmpty)
    }

    // MARK: Window

    struct WindowFixture {
        let window: DualPaneViewModel
        let model: RemoteEditsModel
        let opened: Box<[URL]>
        let localOpened: Box<[VFSPath]>
    }

    private func makeWindow() async throws -> WindowFixture {
        let fixture = try await makeModel()
        let (model, opened) = (fixture.model, fixture.opened)
        try await disk.makeDirectory(VFSPath("/Users"))
        try await put("local", at: VFSPath("/Users/l.txt"), on: disk)
        let localOpened = Box<[VFSPath]>([])
        let left = try PaneViewModel(provider: disk, path: VFSPath("/Users"))
        left.onOpenFile = { localOpened.value.append($0.path) }
        let window = try DualPaneViewModel(left: left, right: PaneViewModel(provider: disk, path: VFSPath("/Users")))
        window.fileURLProvider = disk
        let connector = FakeServerConnector()
        connector.providers[profile.id] = server
        window.servers = ServersModel(
            store: ConnectionStore(fileURL: folder.appending(path: "c.json")), secrets: InMemorySecretStore(),
            connector: connector
        )
        window.remoteEdits = model
        window.start()
        try await waitFor { !window.left.isLoading && !window.left.snapshot.rows.isEmpty }
        return WindowFixture(window: window, model: model, opened: opened, localOpened: localOpened)
    }

    @Test func f4OpensLocalFilesInTheirAppAndEditsRemoteOnes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try await makeWindow()
        let (window, model) = (fixture.window, fixture.model)
        let (opened, localOpened) = (fixture.opened, fixture.localOpened)
        try window.left.userDidSelect([], cursor: VFSPath("/Users/l.txt"))
        window.perform(.edit, from: .left)
        #expect(try localOpened.value == [VFSPath("/Users/l.txt")])
        #expect(model.sessions.isEmpty)

        try await window.servers?.save(profile)
        await window.connect(to: profile)
        try await waitFor { !window.left.isLoading && window.left.snapshot.rows.count == 1 }
        try window.left.userDidSelect([], cursor: VFSPath("/home/a.txt"))
        window.perform(.edit, from: .left)
        try await waitFor { model.sessions.count == 1 }
        #expect(opened.value.count == 1)

        // Return (open) on a remote file does the same: the existing session is reopened.
        window.perform(.open, from: .left)
        try await waitFor { opened.value.count == 2 }
        #expect(model.sessions.count == 1)
    }
}

/// A mutable value the test and a `@MainActor` closure share.
@MainActor
final class Box<Value> {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}

// MARK: Quitting

extension RemoteEditsTests {
    /// Answers quit questions from a script and records them.
    @MainActor
    final class QuitScript {
        var answers: [QuitAnswer]
        var asked: [QuitQuestion] = []

        init(_ answers: [QuitAnswer]) {
            self.answers = answers
        }

        func ask(_ question: QuitQuestion) -> QuitAnswer {
            asked.append(question)
            return answers.isEmpty ? .cancel : answers.removeFirst()
        }
    }

    /// A session whose copy was saved but not uploaded yet.
    private func modelWithUnuploadedSave() async throws -> Fixture {
        let fixture = try await makeModel()
        await fixture.model.edit(fixture.file, on: server)
        try await waitFor { fixture.model.sessions.count == 1 }
        let session = try #require(fixture.model.sessions.first)
        try await put("last save", at: session.localPath, on: disk)
        return fixture
    }

    @Test func quitsWithoutAskingWhenEverythingIsUploaded() async throws {
        let fixture = try await makeModel()
        await fixture.model.edit(fixture.file, on: server)
        let script = QuitScript([])
        #expect(await fixture.model.prepareToQuit(ask: script.ask))
        #expect(script.asked.isEmpty)
    }

    @Test func uploadAndQuitUploadsFirst() async throws {
        let fixture = try await modelWithUnuploadedSave()
        let script = QuitScript([.uploadAndQuit])
        #expect(await fixture.model.prepareToQuit(ask: script.ask))
        #expect(script.asked == [.unuploaded(["a.txt"])])
        #expect(try await server.readAll(fixture.file.path) == Data("last save".utf8))
    }

    @Test func cancelKeepsTheAppRunning() async throws {
        let fixture = try await modelWithUnuploadedSave()
        let script = QuitScript([.cancel])
        #expect(await !fixture.model.prepareToQuit(ask: script.ask))
        #expect(try await server.readAll(fixture.file.path) == Data("server text".utf8))
    }

    @Test func uploadThatCantHappenAsksAgain() async throws {
        let fixture = try await modelWithUnuploadedSave()
        // The server file changed meanwhile: the upload stops at the conflict instead.
        try await put("someone else's", at: fixture.file.path, on: server)
        let script = QuitScript([.uploadAndQuit, .cancel])
        #expect(await !fixture.model.prepareToQuit(ask: script.ask))
        #expect(script.asked == [.unuploaded(["a.txt"]), .uploadFailed(["a.txt"])])
        #expect(try await server.readAll(fixture.file.path) == Data("someone else's".utf8))
    }
}
