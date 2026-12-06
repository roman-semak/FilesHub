import Features
import Foundation
import Observation

/// State of Settings ▸ Keyboard: the search, which row is recording, and per-row notes.
@MainActor
@Observable
public final class KeyboardSettingsModel {
    /// One command row.
    public struct Row: Identifiable, Equatable {
        /// The command.
        public let command: KeymapCommand
        /// Its title.
        public let title: String
        /// Its shortcuts, the shown one first.
        public let shortcuts: [KeyShortcut]
        /// Whether the user changed it.
        public let isCustomized: Bool
        /// Shared shortcuts, as text ("⌘R is also assigned to Reload").
        public let conflicts: [String]

        /// The command's id.
        public var id: String {
            command.id
        }
    }

    /// One category with its rows.
    public struct Section: Identifiable, Equatable {
        /// The category.
        public let category: CommandCategory
        /// Its rows, in registry order.
        public let rows: [Row]

        /// The category's title.
        public var id: String {
            category.title
        }
    }

    /// The store being edited.
    public let store: KeymapStore
    /// The search text: matches titles, ids and shortcuts.
    public var query = ""
    /// The command whose new shortcut is being typed.
    public private(set) var recording: KeymapCommand?
    /// The last message per row (a reserved shortcut, a shortcut taken from another command).
    public private(set) var notes: [KeymapCommand: String] = [:]

    /// Creates the model.
    public init(store: KeymapStore) {
        self.store = store
    }

    /// Rows matching ``query``, grouped by category; empty categories are left out.
    public var sections: [Section] {
        let keymap = store.keymap
        let rows = store.allCommands.compactMap { command -> Row? in
            let row = makeRow(command, keymap: keymap)
            return matches(row) ? row : nil
        }
        return CommandCategory.allCases.compactMap { category in
            let inCategory = rows.filter { $0.command.info.category == category }
            return inCategory.isEmpty ? nil : Section(category: category, rows: inCategory)
        }
    }

    /// Starts recording a shortcut for `command` (the next key press is taken).
    public func startRecording(_ command: KeymapCommand) {
        recording = command
        notes[command] = nil
    }

    /// Stops recording without a change.
    public func cancelRecording() {
        recording = nil
    }

    /// Takes a key press while recording.
    public func record(_ shortcut: KeyShortcut) {
        guard let command = recording else { return }
        recording = nil
        switch store.assign(shortcut, to: command) {
        case let .reserved(name):
            notes[command] = String(localized: "\(shortcut.displayString) is reserved for \(name).", bundle: .module)
        case let .assigned(taken) where !taken.isEmpty:
            let titles = taken.map(store.title(of:)).joined(separator: ", ")
            notes[command] = String(
                localized: "\(shortcut.displayString) was removed from \(titles).", bundle: .module
            )
        case .assigned:
            notes[command] = nil
        }
    }

    /// Tells the row that the pressed key can't be a shortcut.
    public func rejectKey(for command: KeymapCommand) {
        recording = nil
        notes[command] = String(localized: "This key can’t be used in a shortcut.", bundle: .module)
    }

    /// Removes one shortcut.
    public func remove(_ shortcut: KeyShortcut, from command: KeymapCommand) {
        store.remove(shortcut, from: command)
        notes[command] = nil
    }

    /// Resets one command.
    public func reset(_ command: KeymapCommand) {
        store.reset(command)
        notes[command] = nil
    }

    /// Resets every command.
    public func resetAll() {
        store.resetAll()
        notes = [:]
    }

    private func makeRow(_ command: KeymapCommand, keymap: Keymap) -> Row {
        let conflicts = keymap.conflicts(for: command.id).map { conflict in
            let others = conflict.commands.filter { $0 != command.id }
                .compactMap { KeymapCommand(id: $0).map(store.title(of:)) }.joined(separator: ", ")
            return String(
                localized: "\(conflict.shortcut.displayString) is also assigned to \(others).", bundle: .module
            )
        }
        var shortcuts = keymap.shortcuts(for: command.id)
        if let shown = keymap.displayShortcut(for: command), let index = shortcuts.firstIndex(of: shown) {
            shortcuts.insert(shortcuts.remove(at: index), at: 0)
        }
        return Row(
            command: command, title: store.title(of: command), shortcuts: shortcuts,
            isCustomized: store.isCustomized(command), conflicts: conflicts
        )
    }

    private func matches(_ row: Row) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return row.title.range(of: query, options: options) != nil
            || row.command.id.range(of: query, options: options) != nil
            || row.shortcuts.contains { $0.displayString.range(of: query, options: options) != nil }
    }
}
