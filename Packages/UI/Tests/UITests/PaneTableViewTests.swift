import AppKit
import Core
import Testing
@testable import UI

@MainActor
@Suite struct PaneTableViewTests {
    @Test func coordinatorServesRowsAndCells() throws {
        let items = try [
            FileItem(path: VFSPath("/a.txt"), kind: .file, size: 2048),
            FileItem(path: VFSPath("/dir"), kind: .directory),
        ]
        let coordinator = PaneTableView(items: items).makeCoordinator()
        let tableView = NSTableView()
        #expect(coordinator.numberOfRows(in: tableView) == 2)

        let column = NSTableColumn(identifier: PaneColumn.name.identifier)
        let cell = coordinator.tableView(tableView, viewFor: column, row: 0) as? NSTableCellView
        #expect(cell?.textField?.stringValue == "a.txt")
        #expect(coordinator.tableView(tableView, viewFor: column, row: 99) == nil)
    }

    @Test func unknownSizeShowsDash() throws {
        let item = try FileItem(path: VFSPath("/dir"), kind: .directory)
        #expect(PaneTableView.Coordinator.text(for: item, column: .size) == "—")
    }

    @Test func updateIgnoresIdenticalItems() throws {
        let items = try [FileItem(path: VFSPath("/a"), kind: .file)]
        let coordinator = PaneTableView(items: items).makeCoordinator()
        coordinator.update(items: items, tableView: nil)
        #expect(coordinator.items == items)
        coordinator.update(items: [], tableView: nil)
        #expect(coordinator.items.isEmpty)
    }
}
