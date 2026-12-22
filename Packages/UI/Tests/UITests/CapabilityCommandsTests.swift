import AppKit
import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Acts like S3: everything goes to `base`, but `move` is declared as copy + delete.
private struct CopyMoveProvider: FileSystemProvider {
    let base: InMemoryProvider

    var id: ProviderID {
        base.id
    }

    var capabilities: ProviderCapabilities {
        base.capabilities.union(.moveIsCopy)
    }

    func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        base.list(path)
    }

    func stat(_ path: VFSPath) async throws -> FileItem {
        try await base.stat(path)
    }

    func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        base.read(path, range: range)
    }

    func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try await base.write(path, options: options)
    }

    func move(_ from: VFSPath, to: VFSPath) async throws {
        try await base.move(from, to: to)
    }

    func delete(_ path: VFSPath, recursive: Bool) async throws {
        try await base.delete(path, recursive: recursive)
    }

    func makeDirectory(_ path: VFSPath) async throws {
        try await base.makeDirectory(path)
    }

    func watch(_ path: VFSPath) -> AsyncStream<ChangeEvent>? {
        base.watch(path)
    }
}

/// Commands the file system can't do are refused; moves that copy and delete are confirmed.
@MainActor
struct CapabilityCommandsTests {
    private let memory = InMemoryProvider()

    private func makeWindow(_ provider: any FileSystemProvider) async throws -> DualPaneViewModel {
        for folder in ["/left", "/right"] {
            try await memory.makeDirectory(VFSPath(folder))
        }
        try await memory.writeAll(VFSPath("/left/a.txt"), data: Data("a".utf8))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: VFSPath("/left")),
            right: PaneViewModel(provider: provider, path: VFSPath("/right"))
        )
        window.pasteboard = NSPasteboard(name: NSPasteboard.Name("DualPaneTests-\(UUID().uuidString)"))
        window.start()
        try await waitFor { window.left.snapshot.rows.count == 1 && !window.right.isLoading }
        let path = try VFSPath("/left/a.txt")
        window.left.userDidSelect([path], cursor: path)
        return window
    }

    @Test func commandsNeedTheirCapabilities() {
        let all = ProviderCapabilities.readWrite
        let supported = { (command: PaneCommand, active: ProviderCapabilities, other: ProviderCapabilities) in
            command.isSupported(active: active, other: other, sameProvider: false)
        }
        #expect(PaneCommand.allCases.allSatisfy { supported($0, all, all) })
        #expect(!supported(.rename, all.subtracting(.move), all))
        #expect(!supported(.newFolder, all.subtracting(.makeDirectory), all))
        #expect(!supported(.newFile, all.subtracting(.write), all))
        #expect(!supported(.paste, all.subtracting(.write), all))
        #expect(!supported(.trash, all.subtracting(.delete), all))
        #expect(!supported(.deletePermanently, all.subtracting(.delete), all))
        #expect(!supported(.copyToOtherPane, all, all.subtracting(.write)))
        #expect(supported(.copyToOtherPane, all.subtracting(.write), all), "a read-only source can be copied from")
        #expect(!supported(.moveToOtherPane, all.subtracting(.delete), all), "the source must be deletable")
        #expect(supported(.moveToOtherPane, all.subtracting(.move), all), "across systems a move is copy + delete")
        #expect(!PaneCommand.moveToOtherPane.isSupported(
            active: all.subtracting(.move), other: all, sameProvider: true
        ), "within one system it is a `move`")
        #expect(supported(.open, [], []), "navigation needs nothing")
    }

    private func isEnabledInContextMenu(
        _ window: DualPaneViewModel, _ command: PaneCommand, onItem: Bool = true
    ) -> Bool? {
        for case let .command(item) in window.contextMenuEntries(onItem: onItem) where item.command == .pane(command) {
            return item.isEnabled
        }
        return nil
    }

    @Test func contextMenuOffersWhatALocalFolderCanDo() async throws {
        let window = try await makeWindow(memory)
        #expect(isEnabledInContextMenu(window, .trash) == true)
        #expect(isEnabledInContextMenu(window, .rename) == true)
        #expect(isEnabledInContextMenu(window, .newFolder, onItem: false) == true)
        #expect(isEnabledInContextMenu(window, .newFile) == true, "New File is on a file's menu too")
        #expect(isEnabledInContextMenu(window, .newFile, onItem: false) == true)
    }

    @Test func contextMenuDisablesWhatTheLocationCannotDo() async throws {
        let readOnly = FaultyProvider(base: memory, hiding: [.move, .makeDirectory, .write, .delete])
        let window = try await makeWindow(readOnly)
        #expect(isEnabledInContextMenu(window, .trash) == false)
        #expect(isEnabledInContextMenu(window, .deletePermanently) == false)
        #expect(isEnabledInContextMenu(window, .rename) == false)
        #expect(isEnabledInContextMenu(window, .newFolder, onItem: false) == false)
        #expect(isEnabledInContextMenu(window, .newFile) == false)
        #expect(isEnabledInContextMenu(window, .newFile, onItem: false) == false)
        #expect(isEnabledInContextMenu(window, .open) == true, "opening needs nothing")
    }

    @Test func unsupportedCommandsOpenNoDialog() async throws {
        let readOnly = FaultyProvider(base: memory, hiding: [.move, .makeDirectory, .write, .delete])
        let window = try await makeWindow(readOnly)
        for command in [PaneCommand.rename, .newFolder, .newFile, .deletePermanently, .trash, .moveToOtherPane] {
            #expect(!window.canPerform(command, from: .left))
            window.perform(command, from: .left)
            #expect(window.prompt == nil, "\(command)")
        }
        #expect(window.canPerform(.copyToOtherPane, from: .left) == false, "the other pane is read-only too")
    }

    @Test func f6OnACopyMoveProviderSaysSoInItsDialog() async throws {
        let window = try await makeWindow(CopyMoveProvider(base: memory))
        window.perform(.moveToOtherPane, from: .left)
        guard case let .transfer(draft) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        #expect(draft.isCopyThenDelete)
        window.dismissPrompt()
        window.perform(.copyToOtherPane, from: .left)
        guard case let .transfer(copy) = window.prompt else {
            Issue.record("expected a transfer prompt")
            return
        }
        #expect(!copy.isCopyThenDelete, "a copy is a copy everywhere")
        window.dismissPrompt()
        window.perform(.rename, from: .left)
        guard case let .name(rename) = window.prompt else {
            Issue.record("expected a name prompt")
            return
        }
        #expect(rename.isCopyThenDelete)
        #expect(window.left.renaming == nil, "the dialog has to say it copies, so no editing in place")
    }

    @Test func pastedMovesAreConfirmedOnceBeforeTheyStart() async throws {
        let window = try await makeWindow(CopyMoveProvider(base: memory))
        window.perform(.copyItems, from: .left)
        window.perform(.moveHere, from: .right)
        guard case let .moveWarning(draft) = window.prompt else {
            Issue.record("expected the move warning")
            return
        }
        #expect(OperationPromptSheet.moveWarningTitle(draft) == "Move “a.txt”?")
        #expect(window.operations.items.isEmpty, "nothing runs before the confirmation")
        await window.confirmMoveWarning(draft)
        #expect(window.prompt == nil)
        #expect(try await memory.stat(VFSPath("/right/a.txt")).kind == .file)
        #expect(await (try? memory.stat(VFSPath("/left/a.txt"))) == nil)
    }

    @Test func ordinaryProvidersMoveWithoutTheWarning() async throws {
        let window = try await makeWindow(memory)
        window.perform(.copyItems, from: .left)
        window.perform(.moveHere, from: .right)
        #expect(window.prompt == nil)
        try await waitFor { window.operations.items.contains { !$0.isActive } }
        #expect(try await memory.stat(VFSPath("/right/a.txt")).kind == .file)
    }
}
