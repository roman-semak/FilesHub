import AppKit
import Features
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// The shortcuts DualPane had before the keymap existed (M6: `PaneKeymap` plus the menus), in
/// `keymap.json` spelling. The ids are pinned too: they are what `keymap.json` stores.
let todaysShortcuts: [String: [String]] = [
    "pane.open": ["cmd+down", "return", "enter"], "pane.goUp": ["cmd+up", "backspace"],
    "pane.back": ["cmd+["], "pane.forward": ["cmd+]"], "pane.switchPane": ["tab", "shift+tab"],
    "pane.toggleHidden": ["shift+cmd+."], "pane.reload": ["cmd+r"], "pane.quickLook": ["cmd+y", "space"],
    "pane.calculateSizes": ["opt+cmd+s", "opt+space"], "pane.expand": ["right"], "pane.collapse": ["left"],
    "pane.newTab": ["cmd+t"], "pane.closeTab": ["ctrl+w"], "pane.nextTab": ["shift+cmd+]", "ctrl+tab"],
    "pane.previousTab": ["shift+cmd+[", "ctrl+shift+tab"], "pane.copyToOtherPane": ["f5"], "pane.edit": ["f4"],
    "pane.moveToOtherPane": ["f6"], "pane.rename": ["shift+f6", "f2"], "pane.batchRename": ["ctrl+m"],
    "pane.newFolder": ["shift+cmd+n", "f7"], "pane.newFile": ["opt+cmd+n"], "pane.trash": ["cmd+backspace", "f8"],
    "pane.deletePermanently": ["opt+cmd+backspace", "shift+f8"], "pane.copyItems": ["cmd+c"],
    "pane.paste": ["cmd+v"], "pane.moveHere": ["opt+cmd+v"], "pane.search": ["cmd+f", "opt+f7"],
    "pane.uninstallApp": [], "pane.openInTerminal": ["ctrl+opt+t"], "pane.view": ["f3"],
    "pane.editBuiltIn": ["shift+f4"], "pane.openArchive": ["ctrl+pagedown"], "pane.createArchive": ["opt+f5"],
    "pane.exitArchive": [], "pane.pinFolder": ["ctrl+cmd+t"], "pane.pinCurrentFolder": [],
    "pane.viewAsList": ["cmd+1"], "pane.viewAsIcons": ["cmd+2"], "pane.viewAsGrid": ["cmd+3"],
    "pane.zoomIn": ["cmd+=", "shift+cmd+="], "pane.zoomOut": ["cmd+-"], "pane.zoomReset": ["cmd+0"],
    "window.quickOpen": ["cmd+p"], "window.compareFolders": ["ctrl+cmd+c"], "window.connectToServer": ["shift+cmd+k"],
    "window.undo": ["cmd+z"], "window.redo": ["shift+cmd+z"], "window.mountInFinder": [],
    "window.unmountFromFinder": [], "window.showSearchResults": ["shift+cmd+return"],
]

@MainActor
struct KeymapTests {
    private func shortcut(_ text: String) throws -> KeyShortcut {
        try #require(KeyShortcut(parsing: text))
    }

    @Test func defaultsEqualTodaysShortcuts() throws {
        let keymap = Keymap.standard
        #expect(Set(keymap.commands) == Set(todaysShortcuts.keys), "ids are stable")
        #expect(KeymapCommand.allCases.count == todaysShortcuts.count)
        for (id, texts) in todaysShortcuts {
            let expected = try texts.map(shortcut)
            #expect(keymap.shortcuts(for: id) == expected, "\(id)")
            #expect(KeymapCommand(id: id)?.id == id)
        }
        #expect(keymap.conflicts.isEmpty)
        for binding in keymap.bindings {
            for key in binding.shortcuts {
                #expect(ReservedShortcut.match(key, for: binding.command, in: Keymap.reserved) == nil, "\(key)")
            }
        }
    }

    @Test func menuShortcutsAreTheOnesTheMenusHad() {
        let menus: [KeymapCommand: String] = [
            .pane(.open): "⌘↓", .pane(.goUp): "⌘↑", .pane(.quickLook): "⌘Y", .pane(.newFolder): "⇧⌘N",
            .pane(.trash): "⌘⌫", .pane(.search): "⌘F", .pane(.rename): "⇧F6", .pane(.view): "F3",
            .pane(.openArchive): "⌃⇟", .window(.compareFolders): "⌃⌘C", .window(.quickOpen): "⌘P",
        ]
        for (command, text) in menus {
            #expect(Keymap.standard.menuShortcut(for: command)?.displayString == text, "\(command)")
        }
        for command in MenuLayout.paneOnly where command != .pane(.copyItems) && command != .pane(.paste) {
            #expect(Keymap.standard.menuShortcut(for: command) == nil, "\(command) keys stay in the pane")
        }
    }

    @Test func finderPresetDiffers() throws {
        let finder = KeymapPreset.finderLike.keymap
        #expect(try finder.command(for: shortcut("return")) == "pane.rename")
        #expect(try finder.command(for: shortcut("backspace")) == nil)
        #expect(try finder.command(for: shortcut("cmd+o")) == "pane.open")
        #expect(finder.conflicts.isEmpty)
    }

    @Test func contextMenusHoldTheRightCommands() {
        let commands = { (entries: [MenuLayout.Entry]) in
            Set(entries.compactMap { entry -> KeymapCommand? in
                if case let .command(command) = entry {
                    command
                } else {
                    nil
                }
            })
        }
        let item = commands(MenuLayout.itemContextMenu)
        let empty = commands(MenuLayout.emptyContextMenu)
        #expect(item.contains(.pane(.trash)) && item.contains(.pane(.deletePermanently)) && item
            .contains(.pane(.rename)))
        #expect(!empty.contains(.pane(.trash)), "nothing to trash on the empty part")
        #expect(empty.contains(.pane(.newFolder)) && empty.contains(.pane(.paste)))
        #expect(item.contains(.pane(.newFolder)) && item.contains(.pane(.newFile)), "a full folder has no empty space")
        #expect(empty.contains(.pane(.newFile)))
        for layout in [MenuLayout.itemContextMenu, MenuLayout.emptyContextMenu] {
            #expect(layout.first != .divider && layout.last != .divider)
            #expect(
                zip(layout, layout.dropFirst()).allSatisfy { $0 != .divider || $1 != .divider },
                "no double dividers"
            )
        }
    }

    @Test func everyCommandHasOneMenuPlaceOrIsPaneOnly() {
        let placed = MenuLayout.all.flatMap(\.self).compactMap { entry -> KeymapCommand? in
            if case let .command(command) = entry {
                command
            } else {
                nil
            }
        }
        #expect(placed.count == Set(placed).count, "no command is in two menus")
        #expect(Set(placed).union(MenuLayout.paneOnly) == Set(KeymapCommand.allCases))
        #expect(Set(placed).isDisjoint(with: MenuLayout.paneOnly))
    }

    /// Every shortcut runs one command: at most one menu item holds it, and that item's command
    /// is the one the pane would run (the pane never sees it then).
    private func expectOneCommandPerKey(_ keymap: Keymap) {
        var holders: [KeyShortcut: KeymapCommand] = [:]
        for command in KeymapCommand.allCases where !MenuLayout.paneOnly.contains(command) {
            guard let key = keymap.menuShortcut(for: command) else { continue }
            #expect(holders[key] == nil, "\(key) is on two menu items")
            holders[key] = command
            #expect(keymap.command(keyCode: key.keyCode, modifiers: key.eventModifiers) == command)
            #expect(key.swiftUIShortcut != nil, "\(key) can be a menu shortcut")
        }
    }

    @Test func menusAndPaletteAgreeWithTheKeymap() throws {
        let store = try makeStore()
        expectOneCommandPerKey(store.keymap)
        try store.assign(shortcut("cmd+r"), to: .pane(.newTab))
        try store.assign(shortcut("f9"), to: .window(.quickOpen))
        expectOneCommandPerKey(store.keymap)

        let memory = InMemoryProvider()
        let window = DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: .root), right: PaneViewModel(provider: memory, path: .root)
        )
        window.keymap = store.keymap
        for descriptor in CommandRegistry.descriptors(for: window) {
            guard let command = KeymapCommand(id: descriptor.id) else { continue }
            if let menu = store.keymap.menuShortcut(for: command) {
                #expect(descriptor.shortcut == menu, "palette and menu show the same key for \(command)")
            }
        }
        let newTab = CommandRegistry.descriptors(for: window).first { $0.id == "pane.newTab" }
        #expect(newTab?.shortcut?.displayString == "⌘R")
        let reload = CommandRegistry.descriptors(for: window).first { $0.id == "pane.reload" }
        #expect(reload?.shortcut == nil, "⌘R was taken from Reload")
        #expect(MenuItems.title(of: .pane(.reload), model: window) == PaneCommand.reload.info.title)
    }

    private func makeStore(defaults: UserDefaults? = nil) throws -> KeymapStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeymapTests-\(UUID().uuidString)", isDirectory: true)
        let suite = try defaults ?? #require(UserDefaults(suiteName: "KeymapTests-\(UUID().uuidString)"))
        return KeymapStore(file: KeymapFile(directory: directory), defaults: suite)
    }

    @Test func overridesApplyAndPersist() throws {
        let store = try makeStore()
        #expect(try store.assign(shortcut("f9"), to: .pane(.reload)) == .assigned(takenFrom: []))
        #expect(store.keymap.paneCommand(keyCode: 101, modifiers: .function) == .reload)
        #expect(store.keymap.displayShortcut(for: .pane(.reload))?.displayString == "F9", "the new key comes first")
        #expect(store.isCustomized(.pane(.reload)))

        let again = try KeymapStore(
            file: KeymapFile(directory: store.fileURL.deletingLastPathComponent()),
            defaults: #require(UserDefaults(suiteName: "KeymapTests-\(UUID().uuidString)"))
        )
        #expect(again.keymap == store.keymap, "read back from keymap.json")

        try store.remove(shortcut("cmd+r"), from: .pane(.reload))
        #expect(store.keymap.paneCommand(keyCode: 15, modifiers: .command) == nil)
        store.reset(.pane(.reload))
        #expect(store.keymap == .standard)
        #expect(store.overrides.bindings.isEmpty)
    }

    @Test func recordingTakesTheKeyFromAnotherCommand() throws {
        let store = try makeStore()
        let result = try store.assign(shortcut("cmd+r"), to: .pane(.newTab))
        #expect(result == .assigned(takenFrom: [.pane(.reload)]))
        #expect(store.keymap.paneCommand(keyCode: 15, modifiers: .command) == .newTab)
        #expect(store.keymap.conflicts.isEmpty)
        store.resetAll()
        #expect(store.keymap == .standard)
    }

    @Test func reservedShortcutsAreRefused() throws {
        let store = try makeStore()
        guard case .reserved = try store.assign(shortcut("cmd+q"), to: .pane(.reload)) else {
            Issue.record("⌘Q must be refused")
            return
        }
        guard case .reserved = try store.assign(shortcut("cmd+k"), to: .pane(.reload)) else {
            Issue.record("⌘K is the palette")
            return
        }
        #expect(try store.assign(shortcut("cmd+c"), to: .pane(.copyItems)) == .assigned(takenFrom: []))
        #expect(store.keymap == .standard)
    }

    @Test func invalidFileEntriesAreReported() throws {
        let store = try makeStore()
        let json = #"{"bindings": {"pane.nope": ["f1"], "pane.reload": ["cmd+banana", "f9"]}}"#
        try FileManager.default.createDirectory(
            at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(json.utf8).write(to: store.fileURL)
        store.reload()
        #expect(store.issues.count == 2)
        #expect(try store.keymap.shortcuts(for: "pane.reload") == [shortcut("f9")])
    }

    @Test func presetComesFromTheOnboardingPreference() throws {
        let defaults = try #require(UserDefaults(suiteName: "KeymapTests-\(UUID().uuidString)"))
        defaults.set("finderLike", forKey: "keymap.preset")
        let store = try makeStore(defaults: defaults)
        #expect(store.preset == .finderLike)
        #expect(store.keymap.paneCommand(keyCode: 36, modifiers: []) == .rename)
        defaults.set("totalCommander", forKey: "keymap.preset")
        store.reloadPreset()
        #expect(store.keymap.paneCommand(keyCode: 36, modifiers: []) == .open)
        defaults.set("bogus", forKey: "keymap.preset")
        store.reloadPreset()
        #expect(store.preset == .totalCommander)
        store.select(.finderLike)
        #expect(defaults.string(forKey: KeymapStore.presetKey) == "finderLike")
    }

    @Test func settingsModelFiltersAndExplains() throws {
        let model = try KeyboardSettingsModel(store: makeStore())
        #expect(model.sections.flatMap(\.rows).count == KeymapCommand.allCases.count)
        model.query = "f5"
        #expect(Set(model.sections.flatMap(\.rows).map(\.command)) == [.pane(.copyToOtherPane), .pane(.createArchive)])
        model.query = "rename"
        #expect(model.sections.flatMap(\.rows).contains { $0.command == .pane(.batchRename) })
        model.query = ""

        model.startRecording(.pane(.newTab))
        try model.record(shortcut("cmd+r"))
        #expect(model.recording == nil)
        #expect(model.notes[.pane(.newTab)]?.contains("⌘R") == true)
        let row = model.sections.flatMap(\.rows).first { $0.command == .pane(.newTab) }
        #expect(row?.shortcuts.first?.displayString == "⌘R")
        #expect(row?.isCustomized == true)

        model.startRecording(.pane(.reload))
        try model.record(shortcut("cmd+q"))
        #expect(model.notes[.pane(.reload)] != nil)
    }
}
