import Foundation

/// The user's changes on top of a preset, as stored in `keymap.json`:
///
/// ```json
/// { "version": 1, "bindings": { "pane.newFolder": ["f7"], "pane.reload": [] } }
/// ```
///
/// The preset itself is a preference (`keymap.preset` in `UserDefaults`, shared with onboarding),
/// not part of this file.
///
/// A command listed in `bindings` gets exactly those shortcuts (an empty list unbinds it);
/// commands not listed keep the preset's.
public struct KeymapOverrides: Sendable, Equatable {
    /// Command id → replacement shortcuts.
    public var bindings: [String: [KeyShortcut]]

    /// Creates overrides.
    public init(bindings: [String: [KeyShortcut]] = [:]) {
        self.bindings = bindings
    }

    /// `base` with these overrides applied. Ids `base` doesn't know are ignored.
    public func applied(to base: Keymap) -> Keymap {
        bindings.reduce(base) { keymap, entry in keymap.setting(entry.value, for: entry.key) }
    }

    /// Drops overrides that equal the base, so the file only holds real changes.
    public func normalized(against base: Keymap) -> KeymapOverrides {
        var copy = self
        copy.bindings = bindings.filter { base.contains($0.key) && base.shortcuts(for: $0.key) != $0.value }
        return copy
    }

    // MARK: JSON

    /// The file as written: plain strings, so a bad entry can be reported instead of failing the file.
    private struct FileFormat: Codable {
        var version: Int?
        var bindings: [String: [String]]?
    }

    /// Pretty-printed JSON with sorted keys, so hand edits and diffs stay readable.
    public func encoded() throws -> Data {
        let file = FileFormat(
            version: 1,
            bindings: bindings.mapValues { $0.map(\.stringValue) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(file)
    }

    /// Reads `keymap.json`. Entries for unknown commands, shortcuts that don't parse and reserved
    /// shortcuts are skipped and reported; the rest still applies.
    /// - Parameters:
    ///   - data: the file's bytes.
    ///   - known: the commands that exist.
    ///   - reserved: shortcuts no command may take.
    public static func decode(
        _ data: Data, known: Keymap, reserved: [ReservedShortcut]
    ) throws -> (KeymapOverrides, [KeymapIssue]) {
        let file = try JSONDecoder().decode(FileFormat.self, from: data)
        var issues: [KeymapIssue] = []
        var overrides = KeymapOverrides()
        for (command, texts) in (file.bindings ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard known.contains(command) else {
                issues.append(.unknownCommand(command))
                continue
            }
            overrides.bindings[command] = texts.compactMap { text in
                shortcut(text, for: command, reserved: reserved, issues: &issues)
            }
        }
        return (overrides, issues)
    }

    private static func shortcut(
        _ text: String, for command: String, reserved: [ReservedShortcut], issues: inout [KeymapIssue]
    ) -> KeyShortcut? {
        guard let shortcut = KeyShortcut(parsing: text) else {
            issues.append(.invalidShortcut(text, command: command))
            return nil
        }
        if let hit = ReservedShortcut.match(shortcut, for: command, in: reserved) {
            issues.append(.reservedShortcut(shortcut, command: command, reservedFor: hit.name))
            return nil
        }
        return shortcut
    }
}
