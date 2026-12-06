import AppKit
import Features
import Observation

/// The app's active keymap: a preset plus the user's changes from `keymap.json`. One per app,
/// shared by every window, the menus and Settings ▸ Keyboard. Every change is saved at once.
///
/// The preset is the `keymap.preset` preference (`totalCommander` / `finderLike`), which
/// onboarding also writes; Total Commander when unset or unknown.
@MainActor
@Observable
public final class KeymapStore {
    /// What recording a shortcut did.
    public enum AssignResult: Equatable, Sendable {
        /// Assigned. The listed commands lost the shortcut to it.
        case assigned(takenFrom: [KeymapCommand])
        /// Not assigned: macOS or the app needs this shortcut (its name attached).
        case reserved(String)
    }

    /// The base preset.
    public private(set) var preset: KeymapPreset = .totalCommander
    /// The user's changes on top of the preset.
    public private(set) var overrides = KeymapOverrides()
    /// The active keymap: the preset with the overrides applied.
    public private(set) var keymap: Keymap = .standard
    /// Problems in `keymap.json` (skipped entries) or saving it.
    public private(set) var issues: [KeymapIssue] = []
    /// The last save error, if saving failed.
    public private(set) var saveError: String?
    /// Commands added at run time (enabled plugins' commands), after the built-in ones.
    public private(set) var extraCommands: [ExtraCommand] = []

    /// The `UserDefaults` key of the preset (shared with onboarding).
    public static let presetKey = "keymap.preset"

    @ObservationIgnored private let file: KeymapFile
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// Creates a store on `file` (overrides) and `defaults` (the preset), and loads both.
    public init(file: KeymapFile, defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
        reload()
    }

    /// The store on `~/Library/Application Support/DualPane/keymap.json`. It reloads the file when
    /// the app becomes active, so hand edits apply after switching back.
    public static func live() -> KeymapStore {
        let store = KeymapStore(file: KeymapFile(directory: KeymapFile.defaultDirectory))
        let center = NotificationCenter.default
        store.observers = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                // `queue: .main` runs this on the main thread; the compiler can't see that through the closure.
                MainActor.assumeIsolated { store.reload() }
            },
            // Onboarding may pick a preset while the app runs.
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { store.reloadPreset() }
            },
        ]
        return store
    }

    /// The file's URL (for "Reveal keymap.json").
    public var fileURL: URL {
        file.url
    }

    /// Reads `keymap.json` again.
    public func reload() {
        let (loaded, problems) = file.load(known: baseKeymap, reserved: Keymap.reserved)
        issues = problems
        overrides = loaded
        preset = storedPreset
        rebuild()
    }

    /// Reads the preset preference again; only rebuilds when it changed.
    public func reloadPreset() {
        let stored = storedPreset
        guard stored != preset else { return }
        preset = stored
        rebuild()
    }

    private var storedPreset: KeymapPreset {
        defaults.string(forKey: Self.presetKey).flatMap(KeymapPreset.init(rawValue:)) ?? .totalCommander
    }

    /// Whether the user changed `command`'s shortcuts.
    public func isCustomized(_ command: KeymapCommand) -> Bool {
        overrides.bindings[command.id] != nil
    }

    /// Records `shortcut` as `command`'s preferred one. A command that had it loses it (the
    /// usual macOS behavior), so a key always runs one command.
    @discardableResult
    public func assign(_ shortcut: KeyShortcut, to command: KeymapCommand) -> AssignResult {
        if let hit = ReservedShortcut.match(shortcut, for: command.id, in: Keymap.reserved) {
            return .reserved(hit.name)
        }
        var taken: [KeymapCommand] = []
        for other in allCommands where other != command {
            let shortcuts = keymap.shortcuts(for: other.id)
            guard shortcuts.contains(shortcut) else { continue }
            overrides.bindings[other.id] = shortcuts.filter { $0 != shortcut }
            taken.append(other)
        }
        overrides.bindings[command.id] = [shortcut] + keymap.shortcuts(for: command.id).filter { $0 != shortcut }
        commit()
        return .assigned(takenFrom: taken)
    }

    /// Removes one shortcut from `command`.
    public func remove(_ shortcut: KeyShortcut, from command: KeymapCommand) {
        overrides.bindings[command.id] = keymap.shortcuts(for: command.id).filter { $0 != shortcut }
        commit()
    }

    /// Gives `command` its preset shortcuts back.
    public func reset(_ command: KeymapCommand) {
        overrides.bindings[command.id] = nil
        commit()
    }

    /// Drops every change; the preset stays.
    public func resetAll() {
        overrides.bindings = [:]
        commit()
    }

    /// Switches the base preset. The user's changes stay on top of it.
    public func select(_ preset: KeymapPreset) {
        self.preset = preset
        defaults.set(preset.rawValue, forKey: Self.presetKey)
        commit()
    }

    /// Writes `keymap.json` if it doesn't exist yet, so it can be shown in Finder.
    public func ensureFileExists() {
        if !FileManager.default.fileExists(atPath: file.url.path) {
            save()
        }
    }

    private func commit() {
        overrides = overrides.normalized(against: baseKeymap)
        rebuild()
        save()
    }

    private func rebuild() {
        keymap = overrides.applied(to: baseKeymap)
    }

    /// The preset plus the extra commands' default shortcuts. Built-in commands come first, so
    /// they keep a shortcut a plugin also asks for (Settings shows the clash).
    private var baseKeymap: Keymap {
        Keymap(preset.keymap.bindings + extraCommands.map {
            Keymap.Binding(command: $0.command.id, shortcuts: $0.defaultShortcuts)
        })
    }

    /// Replaces the extra commands (the plugin manager calls this when plugins change).
    public func setExtraCommands(_ commands: [ExtraCommand]) {
        guard commands != extraCommands else { return }
        extraCommands = commands
        rebuild()
    }

    private func save() {
        do {
            try file.save(overrides)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}
