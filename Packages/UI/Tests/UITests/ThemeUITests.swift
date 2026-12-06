import AppKit
import Core
import Features
import Testing
@testable import UI

/// Themes in panes: applied live, only visible rows re-styled, contrast fallback.
@MainActor
struct ThemeUITests {
    private let red = RGBAColor(red: 0.8, green: 0, blue: 0)

    private func rows(_ names: [String]) throws -> [FileItem] {
        try names.map { try FileItem(path: VFSPath("/\($0)"), kind: .file, size: 1) }
    }

    private func view(_ snapshot: PaneSnapshot, theme: PaneTheme) -> PaneTableView {
        PaneTableView(
            snapshot: snapshot, selectedPaths: [], cursor: nil, selectionRequest: 0, theme: theme,
            sortOrder: FileSortOrder(), isActive: false, accessibilityLabel: "Pane", actions: PaneTableActions()
        )
    }

    private func custom(_ edit: (inout Theme) -> Void) -> PaneTheme {
        var theme = Theme(id: "Mine", name: "Mine")
        edit(&theme)
        return PaneTheme(theme: theme)
    }

    @Test func standardThemeKeepsTheOldLook() {
        #expect(PaneTheme.standard.rowHeight == 20)
        #expect(PaneTheme.standard.appearance == nil)
        #expect(PaneTheme.standard.usesSystemSelection)
        #expect(PaneTheme.standard.customStripe == nil)
        #expect(PaneTheme.standard.color(.text) == .labelColor)
    }

    @Test func themeChangesRestyleWithoutReloadingData() throws {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        scroll.documentView = table
        coordinator.attach(table)
        let snapshot = try PaneSnapshot(version: 1, rows: rows(["a.txt", ".hidden"]), diff: .reloadAll)
        coordinator.update(from: view(snapshot, theme: .standard))
        #expect(coordinator.fullReloadCount == 1)
        #expect(coordinator.themeUpdateCount == 0, "the default theme is already in place")

        let theme = custom {
            $0.appearance = .dark
            $0.colors[.text] = .custom(red)
            $0.colors[.rowStripe] = .custom(RGBAColor(red: 0.2, green: 0.2, blue: 0.2))
            $0.font = ThemeFont(size: 18)
            $0.density = .comfortable
        }
        coordinator.update(from: view(snapshot, theme: theme))
        #expect(coordinator.fullReloadCount == 1, "a theme never rebuilds the rows")
        #expect(coordinator.themeUpdateCount == 1)
        #expect(table.rowHeight == theme.rowHeight)
        #expect(table.rowHeight > 20)
        #expect(table.stripeColor != nil)
        #expect(!table.usesAlternatingRowBackgroundColors)
        #expect(scroll.appearance?.name == .darkAqua)

        let name = try #require(table.tableColumns.first)
        let cell = try #require(coordinator.tableView(table, viewFor: name, row: 0) as? PaneTextCell)
        #expect(cell.textField?.font?.pointSize == 18)
        #expect(cell.textField?.textColor == theme.color(.text))
        let hidden = try #require(coordinator.tableView(table, viewFor: name, row: 1) as? PaneTextCell)
        #expect(hidden.textField?.textColor == PaneTheme.systemColor(.hiddenText))

        coordinator.update(from: view(snapshot, theme: theme))
        #expect(coordinator.themeUpdateCount == 1, "the same theme again changes nothing")
        coordinator.update(from: view(snapshot, theme: .standard))
        #expect(scroll.appearance == nil)
        #expect(table.usesAlternatingRowBackgroundColors)
        #expect(table.rowHeight == 20)
    }

    @Test func markedRowsUseTheMarkedTextColor() {
        let cell = PaneTableView.Coordinator.makeCell(for: .size)
        cell.normalColor = .systemRed
        cell.markedColor = .systemYellow
        #expect(cell.textField?.textColor == .systemRed)
        cell.backgroundStyle = .emphasized
        #expect(cell.textField?.textColor == .systemYellow)
        cell.backgroundStyle = .normal
        #expect(cell.textField?.textColor == .systemRed)
    }

    @Test func gitLettersUseThemeColors() throws {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        coordinator.attach(table)
        let snapshot = try PaneSnapshot(
            version: 1, rows: [FileItem(path: VFSPath("/repo/a.txt"), kind: .file, size: 1)], diff: .reloadAll
        )
        let status = try GitStatusSnapshot(
            root: VFSPath("/repo"),
            report: GitStatusReport(branch: GitBranchStatus(head: "main"), entries: [
                GitStatusEntry(path: "a.txt", status: .added),
            ])
        )
        let theme = custom { $0.colors[.gitAdded] = .custom(red) }
        coordinator.update(from: PaneTableView(
            snapshot: snapshot, selectedPaths: [], cursor: nil, selectionRequest: 0, gitStatus: status,
            theme: theme, sortOrder: FileSortOrder(), isActive: false, accessibilityLabel: "Pane",
            actions: PaneTableActions()
        ))
        let column = try #require(table.tableColumns.first { $0.identifier == PaneColumn.git.identifier })
        let cell = try #require(coordinator.tableView(table, viewFor: column, row: 0) as? PaneTextCell)
        #expect(cell.textField?.stringValue == "A")
        #expect(cell.textField?.textColor == theme.color(.gitAdded))
    }

    @Test func controllerFallsBackToSystemColorsForUnreadableText() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ThemeUITests-\(UUID().uuidString)")
        let defaults = try #require(UserDefaults(suiteName: "ThemeUITests-\(UUID().uuidString)"))
        let store = ThemeStore(
            directory: ThemeDirectory(url: folder) { try FileManager.default.removeItem(at: $0) },
            defaults: defaults
        )
        let copy = try await store.duplicate(.light, name: "Faint")
        var faint = copy
        faint.colors[.text] = .custom(RGBAColor(red: 0.97, green: 0.97, blue: 0.97)) // on white
        faint.colors[.secondaryText] = .custom(RGBAColor(red: 0.55, green: 0.55, blue: 0.55))
        try store.update(faint)
        store.select(faint.id)

        let normal = ThemeController(store: store, increaseContrast: false)
        #expect(normal.paneTheme.theme.colors[.text] == .system, "nearly invisible text always falls back")
        #expect(normal.paneTheme.theme.colors[.secondaryText] == faint.colors[.secondaryText])

        let contrast = ThemeController(store: store, increaseContrast: true)
        #expect(contrast.paneTheme.theme.colors[.secondaryText] == .system)
        contrast.setIncreaseContrast(false)
        #expect(contrast.paneTheme.theme.colors[.secondaryText] == faint.colors[.secondaryText])
        await store.flush()
        try? FileManager.default.removeItem(at: folder)
    }
}
