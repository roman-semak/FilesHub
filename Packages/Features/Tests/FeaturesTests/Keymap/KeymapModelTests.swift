import Foundation
import Testing
@testable import Features

struct KeymapModelTests {
    private func shortcut(_ text: String) throws -> KeyShortcut {
        try #require(KeyShortcut(parsing: text))
    }

    @Test func parsesAndFormatsShortcuts() throws {
        let newFolder = try shortcut("Shift + CMD + n")
        #expect(newFolder == KeyShortcut("N", [.shift, .command], keyCode: 45))
        #expect(newFolder.displayString == "⇧⌘N")
        #expect(newFolder.stringValue == "shift+cmd+n")
        #expect(try shortcut("cmd+shift+n") == newFolder, "modifier order doesn't matter")
        #expect(try shortcut("option+f5").displayString == "⌥F5")
        #expect(try shortcut("ctrl+pagedown").displayString == "⌃⇟")
        #expect(try shortcut("f5").isFunctionKey)
        #expect(try !shortcut("f").isFunctionKey)
        for text in ["", "cmd+", "cmd+banana", "hyper+a", "cmd+cmd+a", "+"] {
            #expect(KeyShortcut(parsing: text) == nil, "\(text)")
        }
    }

    @Test func everyKeyRoundTrips() {
        for key in KeyName.all {
            let made = KeyShortcut(keyCode: key.keyCode, modifiers: [.control, .option])
            #expect(made.flatMap { KeyShortcut(parsing: $0.stringValue) } == made, "\(key.name)")
        }
        #expect(Set(KeyName.all.map(\.keyCode)).count == KeyName.all.count, "key codes are unique")
    }

    @Test func firstCommandOwnsASharedShortcut() throws {
        let keymap = try Keymap([
            .init(command: "a", shortcuts: [shortcut("cmd+r"), shortcut("f9")]),
            .init(command: "b", shortcuts: [shortcut("cmd+r"), shortcut("f10")]),
            .init(command: "c", shortcuts: []),
        ])
        #expect(try keymap.command(for: shortcut("cmd+r")) == "a")
        #expect(try keymap.primaryShortcut(for: "b") == shortcut("f10"))
        #expect(keymap.conflicts.count == 1)
        #expect(keymap.conflicts.first?.owner == "a")
        #expect(keymap.conflicts(for: "b").count == 1)
        #expect(keymap.conflicts(for: "c").isEmpty)
        let fixed = try keymap.setting([shortcut("f10")], for: "b")
        #expect(fixed.conflicts.isEmpty)
        #expect(try fixed.command(for: shortcut("f10")) == "b")
    }

    @Test func overridesRoundTripThroughJSON() throws {
        let base = try Keymap([
            .init(command: "pane.reload", shortcuts: [shortcut("cmd+r")]),
            .init(command: "pane.newFolder", shortcuts: [shortcut("shift+cmd+n"), shortcut("f7")]),
        ])
        let overrides = try KeymapOverrides(bindings: ["pane.reload": [], "pane.newFolder": [shortcut("f7")]])
        let (decoded, issues) = try KeymapOverrides.decode(overrides.encoded(), known: base, reserved: [])
        #expect(issues.isEmpty)
        #expect(decoded == overrides)
        let applied = decoded.applied(to: base)
        #expect(try applied.command(for: shortcut("cmd+r")) == nil)
        #expect(try applied.primaryShortcut(for: "pane.newFolder") == shortcut("f7"))
        let same = try KeymapOverrides(bindings: ["pane.reload": [shortcut("cmd+r")]])
        #expect(same.normalized(against: base).bindings.isEmpty, "an override equal to the base is dropped")
    }

    @Test func invalidEntriesAreReportedAndSkipped() throws {
        let base = try Keymap([.init(command: "pane.reload", shortcuts: [shortcut("cmd+r")])])
        let json = """
        {"bindings": {"pane.nope": ["f1"], "pane.reload": ["cmd+banana", "cmd+q", "f9"]}}
        """
        let reserved = ReservedShortcut.system()
        let (overrides, issues) = try KeymapOverrides.decode(Data(json.utf8), known: base, reserved: reserved)
        #expect(try overrides.bindings == ["pane.reload": [shortcut("f9")]])
        #expect(issues.count == 3)
        #expect(issues.contains(.unknownCommand("pane.nope")))
        #expect(issues.contains(.invalidShortcut("cmd+banana", command: "pane.reload")))
        #expect(issues.contains {
            if case .reservedShortcut = $0 {
                true
            } else {
                false
            }
        })
        #expect(issues.allSatisfy { $0.errorDescription?.isEmpty == false })
    }

    @Test func pluginEntriesSurviveWhileThePluginIsMissing() throws {
        let base = try Keymap([.init(command: "pane.reload", shortcuts: [shortcut("cmd+r")])])
        let json = #"{"bindings": {"plugin.tools.run": ["ctrl+opt+r"]}}"#
        let (overrides, issues) = try KeymapOverrides.decode(Data(json.utf8), known: base, reserved: [])
        #expect(issues.isEmpty)
        #expect(try overrides.bindings == ["plugin.tools.run": [shortcut("ctrl+opt+r")]])
        #expect(overrides.normalized(against: base) == overrides, "kept for when the plugin comes back")
        #expect(overrides.applied(to: base) == base, "but not applied while the keymap doesn't know it")
        #expect(Keymap.isExtensionCommand("plugin.tools.run"))
        #expect(!Keymap.isExtensionCommand("pane.reload"))
    }

    @Test func reservedShortcutsAllowTheirOwnCommand() throws {
        let reserved = ReservedShortcut.system(copyCommand: "pane.copyItems")
        #expect(try ReservedShortcut.match(shortcut("cmd+c"), for: "pane.copyItems", in: reserved) == nil)
        #expect(try ReservedShortcut.match(shortcut("cmd+c"), for: "pane.reload", in: reserved)?.name.isEmpty == false)
        for text in ["cmd+q", "cmd+h", "opt+cmd+h", "cmd+m", "cmd+,", "cmd+tab", "cmd+space"] {
            #expect(try ReservedShortcut.match(shortcut(text), for: "x", in: reserved) != nil, "\(text)")
        }
    }

    @Test func fileSavesAtomicallyAndLoadsBack() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeymapFileTests-\(UUID().uuidString)/DualPane")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let file = KeymapFile(directory: directory)
        let base = try Keymap([.init(command: "pane.reload", shortcuts: [shortcut("cmd+r")])])
        #expect(file.load(known: base, reserved: []).0 == KeymapOverrides(), "no file: no overrides")
        let overrides = try KeymapOverrides(bindings: ["pane.reload": [shortcut("f9")]])
        try file.save(overrides)
        #expect(file.load(known: base, reserved: []).0 == overrides)
        try Data("{ not json".utf8).write(to: file.url)
        let (broken, issues) = file.load(known: base, reserved: [])
        #expect(broken == KeymapOverrides())
        #expect(issues.count == 1)
    }
}
