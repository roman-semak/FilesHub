import AppKit
import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

@MainActor
struct DragDropTests {
    private let local = ProviderID("local")
    private let remote = ProviderID("sftp")

    private func path(_ string: String) throws -> VFSPath {
        try VFSPath(string)
    }

    @Test func dropRulesFollowFinder() throws {
        let ours = try FilePasteboard.Content.items(provider: local, paths: [path("/a/x.txt")])
        let both: NSDragOperation = [.copy, .move, .generic]
        #expect(try DropDecision.make(ours, into: path("/b"), provider: local, allowed: both) == .move)
        #expect(try DropDecision.make(ours, into: path("/b"), provider: local, allowed: .copy) == .copy, "⌥ copies")
        #expect(try DropDecision.make(ours, into: path("/b"), provider: remote, allowed: both) == .copy)
        #expect(try DropDecision.make(ours, into: path("/b"), provider: remote, allowed: .move) == .move, "⌘ moves")

        let finder = try FilePasteboard.Content.fileURLs([path("/Users/me/x.txt")])
        #expect(try DropDecision.make(finder, into: path("/b"), provider: local, allowed: both) == .copy)
    }

    @Test func dropsOntoThemselvesAreRefused() throws {
        let folder = try FilePasteboard.Content.items(provider: local, paths: [path("/a/dir")])
        let all: NSDragOperation = [.copy, .move]
        #expect(try DropDecision.make(folder, into: path("/a/dir"), provider: local, allowed: all) == nil)
        #expect(try DropDecision.make(folder, into: path("/a/dir/sub"), provider: local, allowed: all) == nil)
        #expect(try DropDecision.make(folder, into: path("/a"), provider: local, allowed: all) == nil, "already there")
        #expect(try DropDecision.make(folder, into: path("/a"), provider: remote, allowed: all) == .copy)
        #expect(try DropDecision.make(folder, into: path("/b"), provider: local, allowed: []) == nil)
    }

    @Test func eachDraggedRowIsOnePasteboardItem() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneDrag-\(UUID().uuidString)"))
        let items = try ["/a/x.txt", "/a/y.txt"].map { try FileItem(path: VFSPath($0), kind: .file) }
        FilePasteboard.write(items, provider: local, fileURL: { URL(fileURLWithPath: $0.path.string) }, to: pasteboard)
        #expect(pasteboard.pasteboardItems?.count == 2)
        #expect(FilePasteboard.read(from: pasteboard) == .items(provider: local, paths: items.map(\.path)))
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        #expect(urls?.map(\.path) == ["/a/x.txt", "/a/y.txt"], "Finder sees plain file URLs")
    }

    @Test func coordinatorWritesTheRowAsAFile() throws {
        let coordinator = PaneTableView.Coordinator()
        coordinator.actions.providerID = local
        coordinator.actions.previewURL = { URL(fileURLWithPath: $0.path.string) }
        let table = PaneTableView.Coordinator.makeTableView()
        coordinator.attach(table)
        let view = try PaneTableView(
            snapshot: PaneSnapshot(
                version: 1,
                rows: [FileItem(path: VFSPath("/a/x.txt"), kind: .file)],
                diff: .reloadAll
            ),
            selectedPaths: [], cursor: nil, selectionRequest: 0, root: VFSPath("/a"),
            sortOrder: FileSortOrder(), isActive: true, accessibilityLabel: "pane",
            actions: coordinator.actions
        )
        coordinator.update(from: view)
        let writer = try #require(coordinator.tableView(table, pasteboardWriterForRow: 0) as? NSPasteboardItem)
        #expect(writer.string(forType: .fileURL) == URL(fileURLWithPath: "/a/x.txt").absoluteString)
        #expect(writer.data(forType: FilePasteboard.itemType) != nil)
        #expect(table.registeredDraggedTypes.contains(.fileURL))
    }

    @Test func droppingOnAFolderMovesIntoIt() async throws {
        let memory = InMemoryProvider()
        for folder in ["/left", "/left/inbox", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/right/r.txt"), data: Data("r".utf8))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: VFSPath("/left")),
            right: PaneViewModel(provider: memory, path: VFSPath("/right"))
        )
        let content = try FilePasteboard.Content.items(provider: memory.id, paths: [VFSPath("/right/r.txt")])
        #expect(try window.drop(content, into: VFSPath("/left/inbox"), on: .left, isMove: true))
        #expect(window.activeSide == .left)
        let deadline = ContinuousClock.now + .seconds(5)
        while await (try? memory.stat(VFSPath("/left/inbox/r.txt"))) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(try await memory.readAll(VFSPath("/left/inbox/r.txt")) == Data("r".utf8))
        await #expect(throws: VFSError.self) { _ = try await memory.stat(VFSPath("/right/r.txt")) }

        let unknown = try FilePasteboard.Content.items(provider: ProviderID("elsewhere"), paths: [VFSPath("/x")])
        #expect(try !window.drop(unknown, into: VFSPath("/left"), on: .left, isMove: false))
    }
}
