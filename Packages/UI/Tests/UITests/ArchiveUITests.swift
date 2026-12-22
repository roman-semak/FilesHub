import AppKit
import Core
import Features
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// A stand-in for libarchive: "opening" gives a prepared in-memory tree, and the encoder writes
/// a readable text listing, so the UI flow is tested without real archives.
private struct FakeArchiveService: ArchiveService {
    let content: InMemoryProvider
    var failure: VFSError?

    func canOpen(name: String) -> Bool {
        name.hasSuffix(".zip")
    }

    func open(_: FileItem, in _: any FileSystemProvider) async throws -> any FileSystemProvider {
        if let failure {
            throw failure
        }
        return content
    }

    func makeEncoder(format _: ArchiveFormat) throws -> any ArchiveEncoder {
        TextEncoder()
    }
}

private final class TextEncoder: ArchiveEncoder {
    func begin(_ header: ArchiveEntryHeader) throws -> Data {
        Data("[\(header.path)]".utf8)
    }

    func append(_ data: Data) throws -> Data {
        data
    }

    func finish() throws -> Data {
        Data("<end>".utf8)
    }
}

@MainActor
struct ArchiveUITests {
    private let memory = InMemoryProvider()
    private let archiveContent = InMemoryProvider(id: ProviderID("archive"))

    private func makeWindow(failure: VFSError? = nil) async throws -> (DualPaneViewModel, OpenedFiles) {
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        try await memory.writeAll(VFSPath("/left/x.zip"), data: Data("zip".utf8))
        try await archiveContent.makeDirectory(VFSPath("/inner"))
        try await archiveContent.writeAll(VFSPath("/inner/f.txt"), data: Data("f".utf8))
        let opened = OpenedFiles()
        let left = try PaneViewModel(provider: memory, path: VFSPath("/left"))
        left.onOpenFile = { opened.names.append($0.name) }
        let window = try DualPaneViewModel(left: left, right: PaneViewModel(provider: memory, path: VFSPath("/right")))
        window.archives = FakeArchiveService(content: archiveContent, failure: failure)
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 2 && !window.right.isLoading }
        return (window, opened)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func put(cursorOn name: String, in pane: PaneViewModel) throws {
        let path = try pane.path.appending(name)
        pane.userDidSelect([path], cursor: path)
    }

    @Test func returnOnArchiveBrowsesItAndGoingUpReturns() async throws {
        let (window, opened) = try await makeWindow()
        try put(cursorOn: "x.zip", in: window.left)
        window.perform(.open, from: .left)
        try await waitFor { window.left.provider.id == archiveContent.id && !window.left.isLoading }
        #expect(window.left.locationName == "x.zip")
        #expect(window.left.path == .root)
        #expect(window.left.canGoUp)
        #expect(window.left.snapshot.rows.map(\.name) == ["inner"])
        #expect(opened.names.isEmpty, "an archive isn't handed to the default app")

        try window.left.navigate(to: VFSPath("/inner"))
        try await waitFor { !window.left.isLoading && window.left.snapshot.rows.count == 1 }
        window.left.goUp()
        try await waitFor { window.left.path == .root && !window.left.isLoading }
        window.left.goUp()
        try await waitFor { window.left.provider.id == memory.id && !window.left.isLoading }
        #expect(try window.left.path == VFSPath("/left"))
        #expect(try window.left.cursor == VFSPath("/left/x.zip"), "the cursor comes back to the archive")
        #expect(window.left.onExitRoot == nil, "back on the disk, not in an archive")
    }

    private func openArchiveInLeft(_ window: DualPaneViewModel) async throws {
        try put(cursorOn: "x.zip", in: window.left)
        window.perform(.open, from: .left)
        try await waitFor { window.left.provider.id == archiveContent.id && !window.left.isLoading }
    }

    @Test func backFromTheArchiveRootLeavesIt() async throws {
        let (window, _) = try await makeWindow()
        #expect(!window.isAvailable(.back), "a plain folder with no history has nowhere to go back to")
        try await openArchiveInLeft(window)
        #expect(window.isAvailable(.back), "the archive root offers a way out")
        window.perform(.back, from: .left)
        try await waitFor { window.left.provider.id == memory.id && !window.left.isLoading }
        #expect(try window.left.cursor == VFSPath("/left/x.zip"), "the cursor comes back to the archive")
    }

    @Test func goUpIsAvailableAtTheArchiveRootButNotAtTheDiskRoot() async throws {
        let (window, _) = try await makeWindow()
        try await openArchiveInLeft(window)
        #expect(window.left.path == .root)
        #expect(window.isAvailable(.goUp), "Enclosing Folder must not be grey in the archive root")
        window.perform(.goUp, from: .left)
        try await waitFor { window.left.provider.id == memory.id && !window.left.isLoading }
        window.left.navigate(to: .root)
        try await waitFor { window.left.path == .root && !window.left.isLoading }
        #expect(!window.isAvailable(.goUp), "the root of the disk has no parent")
    }

    @Test func exitArchiveLeavesFromAnyDepthInOneStep() async throws {
        let (window, _) = try await makeWindow()
        #expect(!window.isAvailable(.exitArchive), "nothing to exit on a plain folder")
        try await openArchiveInLeft(window)
        try window.left.navigate(to: VFSPath("/inner"))
        try await waitFor { !window.left.isLoading && window.left.snapshot.rows.count == 1 }
        #expect(window.isAvailable(.exitArchive))
        window.perform(.exitArchive, from: .left)
        try await waitFor { window.left.provider.id == memory.id && !window.left.isLoading }
        #expect(window.left.onExitRoot == nil)
        #expect(try window.left.cursor == VFSPath("/left/x.zip"))
    }

    @Test func theParentRowSaysWhereItGoes() throws {
        #expect(try ParentFolderRow.title(archiveName: "x.zip", path: VFSPath("/")) == "Exit x.zip")
        #expect(try ParentFolderRow.title(archiveName: "x.zip", path: VFSPath("/inner")) == ".. (x.zip)")
        #expect(try ParentFolderRow.title(archiveName: "x.zip", path: VFSPath("/inner/deep")) == ".. (inner)")
    }

    @Test func returnOnOtherFilesOpensThemAsBefore() async throws {
        let (window, opened) = try await makeWindow()
        try put(cursorOn: "a.txt", in: window.left)
        window.perform(.open, from: .left)
        #expect(opened.names == ["a.txt"])
        #expect(window.left.provider.id == memory.id)
    }

    @Test func controlPageDownOpensAnyFileAsArchive() async throws {
        #expect(Keymap.standard.paneCommand(keyCode: 121, modifiers: .control) == .openArchive)
        #expect(Keymap.standard.paneCommand(keyCode: 96, modifiers: .option) == .createArchive)
        let (window, _) = try await makeWindow()
        try put(cursorOn: "a.txt", in: window.left)
        window.perform(.openArchive, from: .left)
        try await waitFor { window.left.provider.id == archiveContent.id }
        #expect(window.left.locationName == "a.txt")
    }

    @Test func failedOpenShowsAnAlertAndKeepsThePane() async throws {
        let (window, _) = try await makeWindow(failure: .permissionDenied(.root))
        try put(cursorOn: "x.zip", in: window.left)
        window.perform(.open, from: .left)
        try await waitFor { window.archiveError != nil }
        #expect(window.archiveError?.serverName == "x.zip")
        #expect(window.left.provider.id == memory.id)
        window.dismissArchiveError()
        #expect(window.archiveError == nil)
    }

    @Test func createArchiveGoesToTheOtherPane() async throws {
        let (window, _) = try await makeWindow()
        try put(cursorOn: "a.txt", in: window.left)
        window.perform(.createArchive, from: .left)
        guard case var .archive(draft) = window.prompt else {
            Issue.record("expected the Create Archive dialog")
            return
        }
        #expect(draft.name == "a")
        #expect(try draft.destination?.path == VFSPath("/right"))
        #expect(draft.fileName == "a.zip")
        #expect(CreateArchiveForm.title(draft) == "Create an archive of “a.txt”")

        draft.name = "../bad"
        #expect(await window.confirmArchive(draft) == false)
        guard case let .archive(refused) = window.prompt else {
            Issue.record("the dialog must stay open")
            return
        }
        #expect(refused.error != nil)

        draft.name = "packed"
        draft.format = .tarGzip
        #expect(await window.confirmArchive(draft))
        try await waitFor { window.operations.items.contains { !$0.isActive } }
        let made = try await memory.readAll(VFSPath("/right/packed.tar.gz"))
        #expect(String(bytes: made, encoding: .utf8) == "[a.txt]a<end>")
    }

    @Test func createArchiveCanStayInThisFolder() async throws {
        let (window, _) = try await makeWindow()
        try put(cursorOn: "a.txt", in: window.left)
        window.perform(.createArchive, from: .left)
        guard case var .archive(draft) = window.prompt else {
            Issue.record("expected the Create Archive dialog")
            return
        }
        draft.toOtherPane = false
        #expect(try draft.destination?.path == VFSPath("/left"))
        #expect(await window.confirmArchive(draft))
        try await waitFor { window.operations.items.contains { !$0.isActive } }
        #expect(try await memory.stat(VFSPath("/left/a.zip")).kind == .file)
    }
}

/// Records files handed to "open with the default app".
@MainActor
private final class OpenedFiles {
    var names: [String] = []
}
