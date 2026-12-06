import AppKit
import Core
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Provider notes (``AnnotatingProvider``) reach the pane and show as badges on their rows only.
@MainActor
struct PaneAnnotationTests {
    private let warning = ItemAnnotation(.warning, "Another item has the same name")

    @Test func annotatedItemsReachTheModelAndOthersDoNot() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFile("/a.txt")
        try await provider.makeFile("/b.txt")
        let path = try VFSPath("/a.txt")
        await provider.base.annotate(path, with: warning)
        let model = try PaneViewModel(provider: provider, path: VFSPath("/"))
        model.start()
        await model.settle()
        #expect(model.annotations == [path: warning])

        // A note that goes away disappears on the next refresh.
        await provider.base.annotate(path, with: nil)
        model.reload()
        await model.settle()
        #expect(model.annotations.isEmpty)
    }

    @Test func providersWithoutTheProtocolAreNeverAsked() async throws {
        let memory = InMemoryProvider()
        let path = try VFSPath("/a.txt")
        try await memory.writeAll(path, data: Data())
        await memory.annotate(path, with: warning)
        // `FaultyProvider` doesn't conform, even though the capability passes through.
        let model = try PaneViewModel(provider: FaultyProvider(base: memory), path: VFSPath("/"))
        model.start()
        await model.settle()
        #expect(model.names == ["a.txt"])
        #expect(model.annotationTask == nil)
        #expect(model.annotations.isEmpty)
    }

    @Test func badgeIsShownOnlyOnAnnotatedRows() throws {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        coordinator.attach(table)
        let rows = try ["a.txt", "b.txt"].map { try FileItem(path: VFSPath("/\($0)"), kind: .file, size: 1) }
        let snapshot = PaneSnapshot(version: 1, rows: rows, diff: .reloadAll)
        coordinator.update(from: view(snapshot, [rows[0].path: warning]))

        let annotated = try #require(nameCell(coordinator, table, row: 0))
        #expect(!annotated.badge.isHidden)
        #expect(annotated.badge.toolTip == warning.message)
        #expect(annotated.badge.accessibilityLabel()?.contains(warning.message) == true)
        #expect(annotated.badge.image != nil)
        let plain = try #require(nameCell(coordinator, table, row: 1))
        #expect(plain.badge.isHidden)
        #expect(plain.badge.toolTip == nil)

        // The note is gone: the row shows no badge, and a recycled cell drops the one it had.
        coordinator.update(from: view(snapshot, [:]))
        #expect(coordinator.annotations.isEmpty)
        #expect(nameCell(coordinator, table, row: 0)?.badge.isHidden == true)
        annotated.setAnnotation(nil)
        #expect(annotated.badge.isHidden)
        #expect(annotated.badge.toolTip == nil)
    }

    private func view(_ snapshot: PaneSnapshot, _ annotations: [VFSPath: ItemAnnotation]) -> PaneTableView {
        PaneTableView(
            snapshot: snapshot, selectedPaths: [], cursor: nil, selectionRequest: 0, annotations: annotations,
            sortOrder: FileSortOrder(), isActive: false, accessibilityLabel: "Pane", actions: PaneTableActions()
        )
    }

    private func nameCell(_ coordinator: PaneTableView.Coordinator, _ table: NSTableView, row: Int) -> PaneNameCell? {
        coordinator.tableView(table, viewFor: table.tableColumns[0], row: row) as? PaneNameCell
    }
}
