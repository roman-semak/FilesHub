import AppKit
import Core
import Testing
import VFS
@testable import UI

/// The field over the name cell, in a real (never shown) window so it can take the keyboard.
@MainActor
struct RenameFieldTests {
    @MainActor
    private final class Harness {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 300),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        private(set) var rows: [FileItem] = []
        private var version = 0
        /// What the field reported: the typed name, or `nil` for cancelled.
        var results: [String?] = []

        init() {
            window.isReleasedWhenClosed = false
            let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
            scrollView.documentView = table
            window.contentView = scrollView
            coordinator.attach(table)
        }

        func show(_ names: [String], renaming: RenameSession?, reload: Bool = false) throws {
            let new = try names.map { try FileItem(path: VFSPath("/\($0)"), kind: .file, size: 1) }
            let diff = reload ? .reloadAll : RowDiff.between(rows, new)
            rows = new
            version += 1
            render(renaming: renaming, diff: diff)
        }

        private func render(renaming: RenameSession?, diff: RowDiff) {
            coordinator.update(from: PaneTableView(
                snapshot: PaneSnapshot(version: version, rows: rows, diff: diff),
                selectedPaths: [],
                cursor: nil,
                selectionRequest: 0,
                renaming: renaming,
                sortOrder: FileSortOrder(),
                isActive: true,
                accessibilityLabel: "Pane",
                actions: PaneTableActions(onRename: { [unowned self] _, name in results.append(name) })
            ))
        }

        var field: RenameField? {
            coordinator.renameField
        }

        var editor: NSTextView? {
            field?.currentEditor() as? NSTextView
        }

        var isTableFocused: Bool {
            window.firstResponder === table
        }

        func type(_ text: String) throws {
            let editor = try #require(editor)
            editor.insertText(text, replacementRange: editor.selectedRange())
        }
    }

    /// A harness editing `notes.txt`, the second of three rows.
    private func editing() throws -> (Harness, RenameSession) {
        let harness = Harness()
        try harness.show(["a", "notes.txt", "z"], renaming: nil)
        let session = RenameSession(item: harness.rows[1])
        try harness.show(["a", "notes.txt", "z"], renaming: session)
        return (harness, session)
    }

    @Test func fieldTakesTheKeyboardWithTheBaseNameSelected() throws {
        let (harness, _) = try editing()
        let field = try #require(harness.field)

        #expect(field.stringValue == "notes.txt")
        #expect(harness.window.firstResponder === harness.editor)
        #expect(harness.editor?.selectedRange() == NSRange(location: 0, length: 5))
        #expect(field.accessibilityLabel() == "New name for notes.txt")
        let row = harness.table.convert(harness.table.rect(ofRow: 1), to: field.superview)
        #expect(abs(field.frame.midY - row.midY) < 1)
    }

    @Test(arguments: [
        #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)),
        #selector(NSResponder.insertBacktab(_:)),
    ])
    func returnAndTabCommitAndFocusReturnsToTheTable(command: Selector) throws {
        let (harness, _) = try editing()
        try harness.type("report")

        harness.editor?.doCommand(by: command)

        #expect(harness.results == ["report.txt"])
        #expect(harness.field == nil)
        #expect(harness.isTableFocused)
        #expect(!harness.table.isRenaming)
    }

    @Test func escapeCancels() throws {
        let (harness, _) = try editing()
        try harness.type("report")

        harness.editor?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))

        #expect(harness.results == [nil])
        #expect(harness.field == nil)
        #expect(harness.isTableFocused)
    }

    @Test func clickingElsewhereCommitsWithoutTakingFocusBack() throws {
        let (harness, _) = try editing()
        try harness.type("report")

        harness.window.makeFirstResponder(nil)

        #expect(harness.results == ["report.txt"])
        #expect(harness.field == nil)
        #expect(!harness.isTableFocused)
    }

    @Test func editingSurvivesDiffsAndReloadsAndFollowsItsItem() throws {
        let (harness, session) = try editing()
        let field = try #require(harness.field)
        try harness.type("report")
        let start = field.frame.minY

        try harness.show(["0", "1", "a", "notes.txt", "z"], renaming: session)
        #expect(harness.coordinator.fullReloadCount == 1, "rows were inserted, not reloaded")
        #expect(harness.field === field)
        #expect(field.frame.minY > start)

        try harness.show(["z", "notes.txt", "a"], renaming: session, reload: true)
        #expect(harness.coordinator.fullReloadCount == 2)
        #expect(harness.field === field)
        #expect(harness.window.firstResponder === harness.editor, "the table must not steal focus")
        #expect(field.stringValue == "report.txt")
        let row = harness.table.convert(harness.table.rect(ofRow: 1), to: field.superview)
        #expect(abs(field.frame.midY - row.midY) < 1)
        #expect(harness.results.isEmpty)
    }

    @Test func removedItemEndsEditingWithoutReporting() throws {
        let (harness, _) = try editing()
        try harness.type("report")

        // The model drops the session together with the row (see `RenameTests`).
        try harness.show(["a", "z"], renaming: nil)

        #expect(harness.field == nil)
        #expect(harness.results.isEmpty, "nothing may be renamed")
        #expect(harness.isTableFocused)
    }

    @Test func appShortcutsReachTheTextNotTheFiles() throws {
        let (harness, _) = try editing()
        let field = try #require(harness.field)
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ characters: String) throws -> Bool {
            try field.performKeyEquivalent(with: #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: harness.window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )))
        }
        let functionKey = String(UnicodeScalar(UInt16(NSF5FunctionKey)).map(Character.init) ?? " ")

        #expect(try press(96, [.function], functionKey), "F5 is swallowed")
        #expect(harness.editor?.string == "notes.txt")
        #expect(try press(51, [.command], "\u{7F}"), "⌘⌫ deletes text, never files")
        #expect(harness.editor?.string == ".txt")
        #expect(try !press(8, [.command], "c"), "⌘C is left to the Edit menu")
        #expect(harness.results.isEmpty)
        // In the Finder-like preset Return is also the Rename menu item: the field takes it first.
        #expect(try press(36, [], "\r"))
        #expect(harness.results == [".txt"])
    }
}
