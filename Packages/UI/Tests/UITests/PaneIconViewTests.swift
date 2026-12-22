import AppKit
import Core
import Features
import Testing
import VFS
@testable import UI

/// The tile view's coordinator without a window, like `PaneTableViewTests`.
@MainActor
struct PaneIconViewTests {
    @MainActor
    private final class Harness {
        let coordinator = PaneIconView.Coordinator()
        let view = PaneNSCollectionView()
        let scrollView = NSScrollView()
        var selections: [Set<VFSPath>] = []
        var commands: [KeymapCommand] = []
        var opened: [String] = []
        var menuRequests: [Bool] = []
        var focused = 0

        init() {
            view.collectionViewLayout = NSCollectionViewFlowLayout()
            view.isSelectable = true
            view.allowsMultipleSelection = true
            view.register(PaneIconItem.self, forItemWithIdentifier: PaneIconItem.identifier)
            scrollView.documentView = view
            coordinator.attach(view)
        }

        func render(
            _ snapshot: PaneSnapshot,
            selected: Set<VFSPath> = [],
            cursor: VFSPath? = nil,
            request: Int = 0,
            mode: PaneViewMode = .icons,
            size: Double = 64
        ) {
            coordinator.update(
                from: PaneIconView(
                    snapshot: snapshot, selectedPaths: selected, cursor: cursor, selectionRequest: request,
                    mode: mode, size: size, isActive: false, accessibilityLabel: "Pane",
                    actions: PaneTableActions(
                        onSelect: { [unowned self] paths, _ in selections.append(paths) },
                        onOpen: { [unowned self] in opened.append($0.name) },
                        onCommand: { [unowned self] in commands.append($0) },
                        onFocus: { [unowned self] in focused += 1 },
                        contextMenu: { [unowned self] onItem in
                            menuRequests.append(onItem)
                            return [PaneIconViewTests.rename]
                        }
                    )
                ),
                in: scrollView
            )
        }
    }

    private static let rename = ContextMenuEntry.command(ContextMenuItem(
        command: .pane(.rename), title: "Rename", symbol: "pencil", isEnabled: true
    ))

    private func items(_ names: [String]) throws -> [FileItem] {
        try names.map { try FileItem(path: VFSPath("/\($0)"), kind: .file, size: 1) }
    }

    @Test func rowsBecomeTilesAndTheModelSelectionIsApplied() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "c"])
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: [rows[1].path], cursor: rows[1].path, request: 1
        )
        #expect(harness.view.numberOfItems(inSection: 0) == 3)
        #expect(harness.view.selectionIndexPaths == [IndexPath(item: 1, section: 0)])
        #expect(harness.selections.isEmpty, "applying the model's own selection is not an echo")
    }

    @Test func smallChangesUpdateTilesWithoutAFullReload() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a", "b", "c"]), diff: .reloadAll))
        let reloads = harness.coordinator.fullReloadCount
        try harness.render(PaneSnapshot(
            version: 2, rows: items(["a", "c", "d"]),
            diff: .incremental(removed: [1], inserted: [2], reloaded: [])
        ))
        #expect(harness.coordinator.fullReloadCount == reloads)
        #expect(harness.coordinator.incrementalUpdateCount == 1)
        #expect(harness.view.numberOfItems(inSection: 0) == 3)
        #expect(harness.coordinator.rows.map(\.name) == ["a", "c", "d"])
    }

    @Test func switchingModeReloadsTheSameRows() throws {
        let harness = Harness()
        let snapshot = try PaneSnapshot(version: 1, rows: items(["a", "b"]), diff: .reloadAll)
        harness.render(snapshot, mode: .icons)
        let reloads = harness.coordinator.fullReloadCount
        harness.render(snapshot, mode: .grid, size: 128)
        #expect(harness.coordinator.fullReloadCount == reloads + 1)
        #expect(harness.coordinator.mode == .grid)
        #expect(harness.coordinator.size == 128)
    }

    @Test func tileSizeFollowsTheChosenSize() throws {
        let harness = Harness()
        let snapshot = try PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll)
        harness.render(snapshot, size: 32)
        let small = (harness.view.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize
        harness.render(snapshot, size: 128)
        let big = (harness.view.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize
        #expect((big?.width ?? 0) > (small?.width ?? 0))
        #expect((big?.height ?? 0) > (small?.height ?? 0))
    }

    @Test func rightClickSelectsTheTileUnderThePointer() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "c"])
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: [rows[0].path], cursor: rows[0].path, request: 1
        )
        let menu = harness.view.contextMenu(atItem: 2)
        #expect(harness.view.selectionIndexPaths == [IndexPath(item: 2, section: 0)])
        #expect(harness.selections.last == [rows[2].path], "the model hears about it")
        #expect(harness.menuRequests == [true])
        #expect(harness.focused >= 1)
        #expect(menu?.items.map(\.title) == ["Rename"])
        #expect(menu?.items.first?.representedObject as? KeymapCommand == .pane(.rename))
    }

    @Test func rightClickInsideASelectionKeepsItAndTheEmptyPartDeselects() throws {
        let harness = Harness()
        let rows = try items(["a", "b"])
        let chosen = Set(rows.map(\.path))
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll), selected: chosen, cursor: rows[1].path, request: 1
        )
        _ = harness.view.contextMenu(atItem: 0)
        #expect(harness.view.selectionIndexPaths.count == 2)
        _ = harness.view.contextMenu(atItem: -1)
        #expect(harness.menuRequests == [true, false])
        #expect(harness.view.selectionIndexPaths.isEmpty, "like Finder: New Folder there means the shown folder")
        #expect(harness.selections.last == [])
    }

    @Test func choosingAMenuItemRunsItsCommand() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a"]), diff: .reloadAll))
        let item = try #require(harness.view.contextMenu(atItem: 0)?.items.first)
        _ = item.target?.perform(item.action, with: item)
        #expect(harness.commands == [.pane(.rename)])
    }

    @Test func doubleClickOpensTheItem() throws {
        let harness = Harness()
        try harness.render(PaneSnapshot(version: 1, rows: items(["a", "b"]), diff: .reloadAll))
        harness.view.onOpenItem?(1)
        #expect(harness.opened == ["b"])
    }

    @Test func quickLookListsTheSelectionCursorFirst() throws {
        let harness = Harness()
        let rows = try items(["a", "b", "c"])
        harness.render(
            PaneSnapshot(version: 1, rows: rows, diff: .reloadAll),
            selected: Set(rows.map(\.path)), cursor: rows[2].path, request: 1
        )
        // No preview URL is configured in this harness, so nothing can be shown, but it must not crash.
        #expect(harness.coordinator.previewItems.isEmpty)
        harness.coordinator.toggleQuickLook()
    }
}

@MainActor
struct PaneViewSettingsTests {
    @Test func zoomStaysInsideTheRangeOfTheMode() {
        var settings = PaneViewSettings(mode: .icons)
        #expect(settings.zoom == PaneViewMode.icons.defaultZoom)
        for _ in 0 ..< 20 {
            settings.step(1)
        }
        #expect(settings.zoom == PaneViewMode.icons.zoomRange.upperBound)
        #expect(!settings.canZoomIn)
        for _ in 0 ..< 20 {
            settings.step(-1)
        }
        #expect(settings.zoom == PaneViewMode.icons.zoomRange.lowerBound)
        #expect(!settings.canZoomOut)
        settings.resetZoom()
        #expect(settings.zoom == PaneViewMode.icons.defaultZoom)
    }

    @Test func eachModeRemembersItsOwnSize() {
        var settings = PaneViewSettings(mode: .icons)
        settings.zoom = 96
        settings.mode = .grid
        #expect(settings.zoom == PaneViewMode.grid.defaultZoom)
        settings.zoom = 200
        settings.mode = .icons
        #expect(settings.zoom == 96)
    }

    @Test func settingsSurviveASave() throws {
        let suite = try #require(UserDefaults(suiteName: "PaneViewSettingsTests.\(UUID().uuidString)"))
        var settings = PaneViewSettings(mode: .grid)
        settings.zoom = 160
        settings.save(to: suite)
        let loaded = PaneViewSettings.load(from: suite)
        #expect(loaded == settings)
        #expect(loaded.mode == .grid && loaded.zoom == 160)
        #expect(try PaneViewSettings.load(from: #require(UserDefaults(suiteName: "PaneViewSettingsTests.none")))
            .mode == .list)
    }

    @Test func listZoomScalesTheThemeFont() {
        let base = PaneTheme.standard
        #expect(base.scaled(by: 1) == base)
        #expect(base.scaled(by: 1.5).theme.font.size > base.theme.font.size)
        #expect(base.scaled(by: 1.5).rowHeight > base.rowHeight)
        #expect(base.scaled(by: 100).theme.font.size == ThemeFont.sizeRange.upperBound, "clamped to the allowed sizes")
    }

    @Test func viewCommandsChangeThePaneAndNewTabsInherit() {
        let pane = PaneViewModel(provider: ScriptedProvider(), path: .root)
        var saved: [PaneViewSettings] = []
        pane.onViewSettingsChange = { saved.append($0) }
        pane.perform(.viewAsGrid)
        pane.perform(.zoomIn)
        #expect(pane.viewSettings.mode == .grid)
        #expect(pane.viewSettings.zoom == PaneViewMode.grid.defaultZoom + PaneViewMode.grid.zoomStep)
        #expect(saved.count == 2, "each change is handed to the app to remember")
        let sibling = pane.makeSibling()
        #expect(sibling.viewSettings == pane.viewSettings)
        sibling.perform(.viewAsList)
        #expect(pane.viewSettings.mode == .grid, "a tab changes on its own")
        #expect(saved.count == 3, "but the app remembers the last choice")
    }

    @Test func zoomCommandsAreOffAtTheLimits() {
        let pane = PaneViewModel(provider: ScriptedProvider(), path: .root)
        pane.perform(.viewAsIcons)
        for _ in 0 ..< 20 {
            pane.perform(.zoomIn)
        }
        #expect(!pane.canPerformView(.zoomIn))
        #expect(pane.canPerformView(.zoomOut))
        #expect(pane.canPerformView(.viewAsList))
    }

    @Test func theViewMenuAndTheEmptyMenuHoldTheViewCommands() {
        let inView = MenuLayout.view.contains(.pane(.viewAsIcons)) && MenuLayout.view.contains(.pane(.zoomReset))
        #expect(inView)
        #expect(MenuLayout.emptyContextMenu.contains(.pane(.viewAsGrid)))
        #expect(PaneCommand.zoomIn.isViewCommand && !PaneCommand.reload.isViewCommand)
    }
}
