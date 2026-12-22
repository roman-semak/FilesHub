import AppKit
import Core
import Testing
@testable import UI

@MainActor
struct PaneTableViewTests {
    private func items(_ names: [String]) throws -> [FileItem] {
        try names.map { try FileItem(path: VFSPath("/\($0)"), kind: .file, size: 1) }
    }

    /// A coordinator attached to a real (window-less) table, plus a log of callbacks.
    @MainActor
    private final class Harness {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        var selections: [Set<VFSPath>] = []
        var sorts: [FileSortOrder] = []
        var commands: [KeymapCommand] = []
        var focused = 0
        /// Whether each right-click asked for the menu of a row (`true`) or of the empty part.
        var menuRequests: [Bool] = []

        init() {
            coordinator.attach(table)
        }

        func render(
            _ snapshot: PaneSnapshot,
            selected: Set<VFSPath> = [],
            cursor: VFSPath? = nil,
            request: Int = 0,
            sort: FileSortOrder = FileSortOrder()
        ) {
            coordinator.update(from: PaneTableView(
                snapshot: snapshot,
                selectedPaths: selected,
                cursor: cursor,
                selectionRequest: request,
                sortOrder: sort,
                isActive: false,
                accessibilityLabel: "Pane",
                actions: PaneTableActions(
                    onSelect: { [unowned self] paths, _ in selections.append(paths) },
                    onSort: { [unowned self] in sorts.append($0) },
                    onCommand: { [unowned self] in commands.append($0) },
                    onFocus: { [unowned self] in focused += 1 },
                    contextMenu: { [unowned self] onItem in
                        menuRequests.append(onItem)
                        return [
                            .command(ContextMenuItem(
                                command: .pane(.rename),
                                title: "Rename",
                                symbol: "pencil",
                                isEnabled: true
                            )),
                            .divider,
                            .command(ContextMenuItem(
                                command: .pane(.trash),
                                title: "Trash",
                                symbol: "trash",
                                isEnabled: false
                            )),
                        ]
                    },
                    previewURL: { $0.name == "skip" ? nil : URL(fileURLWithPath: $0.path.string) }
                )
            ))
        }
    }

    @Test func quickLookShowsSelectedPreviewableRowsCursorFirst() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "skip", "d"])
        let paths = Set(rows.map(\.path))
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: paths,
            cursor: rows[3].path,
            request: 1
        )
        #expect(harness.coordinator.previewItems.map(\.path) == ["/d", "/a", "/b"])
        // Without a window the toggle must be a harmless no-op.
        harness.coordinator.toggleQuickLook()
    }

    @Test func rightClickSelectsTheRowUnderThePointer() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "c"])
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: [rows[0].path],
            cursor: rows[0].path,
            request: 1
        )
        harness.selections.removeAll()
        let menu = harness.table.contextMenu(atRow: 2)
        #expect(harness.table.selectedRowIndexes == [2], "Trash and Rename must act on the clicked row")
        #expect(harness.selections == [[rows[2].path]], "the model hears about it")
        #expect(harness.menuRequests == [true])
        #expect(harness.focused >= 1, "the pane becomes the active one before the menu is built")
        #expect(menu?.items.map(\.title) == ["Rename", "", "Trash"])
        #expect(menu?.items.map(\.isEnabled) == [true, false, false], "enabled state comes from the model")
        #expect(menu?.items[0].representedObject as? KeymapCommand == .pane(.rename))
    }

    @Test func rightClickInsideASelectionKeepsIt() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "c"])
        let chosen = Set(rows.map(\.path))
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: chosen,
            cursor: rows[2].path,
            request: 1
        )
        harness.selections.removeAll()
        _ = harness.table.contextMenu(atRow: 0)
        #expect(harness.table.selectedRowIndexes == [0, 1, 2])
        #expect(harness.selections.isEmpty)
    }

    @Test func rightClickOnTheEmptyPartAsksForTheOtherMenuAndSelectsNothing() throws {
        let harness = Harness()
        let rows = try items(["a", "b"])
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: [rows[1].path],
            cursor: rows[1].path,
            request: 1
        )
        harness.selections.removeAll()
        _ = harness.table.contextMenu(atRow: -1)
        #expect(harness.menuRequests == [false])
        #expect(harness.table.selectedRowIndexes.isEmpty, "like Finder: New Folder there means the shown folder")
        #expect(harness.selections.last == [], "the model hears about it")
    }

    @Test func choosingAMenuItemRunsItsCommand() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll))
        let item = try #require(harness.table.contextMenu(atRow: 0)?.items.first)
        let action = try #require(item.action)
        _ = (item.target as AnyObject).perform(action, with: item)
        #expect(harness.commands == [.pane(.rename)])
    }

    @Test func noMenuWhileANameIsBeingEdited() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll))
        harness.table.isRenaming = true
        #expect(harness.table.contextMenu(atRow: 0) == nil)
        #expect(harness.menuRequests.isEmpty)
    }

    @Test func incrementalDiffUpdatesRowsWithoutFullReload() throws {
        let harness = Harness()
        let first = try items(["a", "b", "c"])
        harness.render(PaneSnapshot(version: 1, rows: first, diff: .reloadAll))
        #expect(harness.table.numberOfRows == 3)
        #expect(harness.coordinator.fullReloadCount == 1)

        let second = try items(["a", "c", "d", "e"])
        harness.render(PaneSnapshot(version: 2, rows: second, diff: RowDiff.between(first, second)))
        #expect(harness.table.numberOfRows == 4)
        #expect(harness.coordinator.fullReloadCount == 1, "small change must not reload everything")
        #expect(harness.coordinator.incrementalUpdateCount == 1)
        let cell = harness.coordinator.tableView(
            harness.table,
            viewFor: harness.table.tableColumns[0],
            row: 2
        ) as? NSTableCellView
        #expect(cell?.textField?.stringValue == "d")
    }

    @Test func skippedVersionFallsBackToFullReload() throws {
        let harness = Harness()
        let first = try items(["a"])
        harness.render(PaneSnapshot(version: 1, rows: first, diff: .reloadAll))
        let third = try items(["a", "b", "c"])
        // Version 2 never reached the table (SwiftUI coalesced updates): its diff can't be trusted.
        harness.render(PaneSnapshot(
            version: 3,
            rows: third,
            diff: .incremental(removed: [], inserted: [2], reloaded: [])
        ))
        #expect(harness.table.numberOfRows == 3)
        #expect(harness.coordinator.fullReloadCount == 2)
    }

    @Test func sameVersionIsIgnored() throws {
        let harness = Harness()
        let snapshot = try PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll)
        harness.render(snapshot)
        harness.render(snapshot)
        #expect(harness.coordinator.fullReloadCount == 1)
    }

    @Test func selectionRequestSelectsCursorRowAndReloadKeepsSelection() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "c"])
        let bPath = try VFSPath("/b")
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: [bPath],
            cursor: bPath,
            request: 1
        )
        #expect(harness.table.selectedRow == 1)
        #expect(harness.selections.isEmpty, "programmatic selection must not echo back to the model")

        // A re-sort reloads everything. The selection follows the path, not the row index.
        let resorted = Array(rows.reversed())
        harness.render(
            PaneSnapshot(version: 2, rows: resorted, diff: .reloadAll),
            selected: [bPath],
            cursor: bPath,
            request: 1
        )
        #expect(harness.table.selectedRow == 1)
        let selectedName = harness.coordinator.rows[harness.table.selectedRow].name
        #expect(selectedName == "b")
    }

    @Test func userSelectionIsReported() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a", "b"]), diff: .reloadAll))
        harness.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        #expect(try harness.selections.last == [VFSPath("/a"), VFSPath("/b")])
    }

    @Test func clickingAColumnHeaderReportsSort() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll))
        #expect(harness.sorts.isEmpty, "the initial sort comes from the model, not the user")
        harness.table.sortDescriptors = [NSSortDescriptor(key: "size", ascending: false)]
        #expect(harness.sorts == [FileSortOrder(key: .size, ascending: false)])
    }

    @Test func boundKeysBecomeCommandsAndOthersFallThrough() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll))
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ chars: String = "") throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code
            ))
        }
        try harness.table.keyDown(with: key(36, [], "\r"))
        try harness.table.keyDown(with: key(48, [], "\t"))
        try harness.table.keyDown(with: key(0, [], "a")) // type-select, not a command
        #expect(harness.commands == [.pane(.open), .pane(.switchPane)])
    }

    @Test func cellTexts() throws {
        let dir = try FileItem(path: VFSPath("/dir"), kind: .directory)
        #expect(PaneTableView.Coordinator.text(for: dir, column: .size) == "—")
        #expect(PaneTableView.Coordinator.text(for: dir, column: .name) == "dir")
    }
}
