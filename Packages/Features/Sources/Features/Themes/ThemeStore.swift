import Foundation
import Observation

/// The themes the app knows: the built-ins plus the user's JSON files, and which one is selected.
///
/// `@Observable` lets SwiftUI views (and the panes) re-render when ``themes`` or the selection
/// change. The store lives on the main actor because views read it; file work runs in
/// ``ThemeDirectory`` off the main actor and is awaited.
@MainActor
@Observable
public final class ThemeStore {
    /// The `UserDefaults` key of the selected theme id.
    public static let selectionKey = "appearance.themeID"

    /// Valid user themes, sorted by name.
    public private(set) var userThemes: [Theme] = []
    /// Files skipped by the last load.
    public private(set) var issues: [ThemeIssue] = []
    /// Id of the selected theme (it may name a file that is gone; see ``selectedTheme``).
    public private(set) var selectedID: String
    /// The last error of a background save, for Settings to show; cleared by the next success.
    public private(set) var saveError: ThemeError?

    /// The folder of user themes.
    public var directoryURL: URL {
        directory.url
    }

    @ObservationIgnored private let directory: ThemeDirectory
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let saveDelay: Duration
    /// Edits are written a moment after the last change, so dragging a color picker doesn't write
    /// a file per mouse move. One pending task per theme id.
    @ObservationIgnored private var pendingSaves: [String: Task<Void, Never>] = [:]

    /// Creates a store on `directory` (tests pass a temp folder) and `defaults` (tests pass a
    /// suite). Call ``reload()`` to read the files.
    public init(
        directory: ThemeDirectory = ThemeDirectory(url: ThemeDirectory.defaultURL),
        defaults: UserDefaults = .standard,
        saveDelay: Duration = .milliseconds(400)
    ) {
        self.directory = directory
        self.defaults = defaults
        self.saveDelay = saveDelay
        selectedID = defaults.string(forKey: Self.selectionKey)
            ?? Self.onboardingChoice(in: defaults)?.id
            ?? Theme.followSystem.id
    }

    /// The `UserDefaults` key where onboarding stores its light/dark/system choice
    /// (`system`, `light` or `dark`). Used only while no theme has been selected here.
    public static let onboardingAppearanceKey = "appearance.theme"

    /// The built-in theme onboarding picked, if it stored a known value.
    private static func onboardingChoice(in defaults: UserDefaults) -> Theme? {
        defaults.string(forKey: onboardingAppearanceKey)
            .flatMap(ThemeAppearance.init(rawValue:))
            .map(Theme.base(for:))
    }

    /// Built-ins first, then user themes.
    public var themes: [Theme] {
        Theme.builtIns + userThemes
    }

    /// The selected theme, or "Follow system" if it no longer exists.
    public var selectedTheme: Theme {
        theme(id: selectedID) ?? .followSystem
    }

    /// The theme with `id`, if any.
    public func theme(id: String) -> Theme? {
        themes.first { $0.id == id }
    }

    /// Reads the Themes folder again. Themes with unsaved edits keep their in-memory version.
    public func reload() async {
        let result = await directory.loadAll()
        let unsaved = userThemes.filter { pendingSaves[$0.id] != nil }
        let unsavedIDs = Set(unsaved.map(\.id))
        let loaded = result.themes.filter { !unsavedIDs.contains($0.id) } + unsaved
        userThemes = Self.sorted(loaded)
        issues = result.issues
        // Onboarding may have stored its choice since launch; it counts until a theme is picked here.
        if defaults.string(forKey: Self.selectionKey) == nil, let choice = Self.onboardingChoice(in: defaults) {
            selectedID = choice.id
        }
    }

    /// Makes `id` the selected theme and remembers it.
    public func select(_ id: String) {
        selectedID = id
        defaults.set(id, forKey: Self.selectionKey)
    }

    /// Changes a user theme now (panes update at once) and writes it shortly after.
    public func update(_ theme: Theme) throws(ThemeError) {
        guard !theme.isBuiltIn else { throw .builtInIsReadOnly }
        guard let index = userThemes.firstIndex(where: { $0.id == theme.id }) else { throw .notFound(id: theme.id) }
        userThemes[index] = theme
        pendingSaves[theme.id]?.cancel()
        let delay = saveDelay
        pendingSaves[theme.id] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.write(theme)
        }
    }

    /// Writes every pending edit now (e.g. when Settings closes, and in tests).
    public func flush() async {
        let pending = pendingSaves.keys.compactMap { id in userThemes.first { $0.id == id } }
        for task in pendingSaves.values {
            task.cancel()
        }
        pendingSaves = [:]
        for theme in pending {
            await write(theme)
        }
    }

    /// Saves a copy of `theme` under a new id as a user theme and returns it. It is not selected.
    @discardableResult
    public func duplicate(_ theme: Theme, name: String? = nil) async throws(ThemeError) -> Theme {
        let copyName = name ?? String(localized: "\(theme.name) Copy", bundle: .module)
        var copy = theme
        copy.id = ThemeDirectory.uniqueID(for: copyName, taken: Set(userThemes.map(\.id)))
        copy.name = copyName
        try await directory.write(copy)
        userThemes = Self.sorted(userThemes + [copy])
        return copy
    }

    /// Deletes a user theme's file (to the Trash in the app). If it was selected, the selection
    /// goes back to "Follow system".
    public func delete(id: String) async throws(ThemeError) {
        guard !id.hasPrefix(Theme.builtInPrefix) else { throw .builtInIsReadOnly }
        pendingSaves[id]?.cancel()
        pendingSaves[id] = nil
        try await directory.delete(id: id)
        userThemes.removeAll { $0.id == id }
        if selectedID == id {
            select(Theme.followSystem.id)
        }
    }

    /// Creates the Themes folder if it doesn't exist yet and returns it (for "Reveal Themes Folder").
    public func prepareDirectory() async throws(ThemeError) -> URL {
        try await directory.createIfNeeded()
        return directory.url
    }

    private func write(_ theme: Theme) async {
        pendingSaves[theme.id] = nil
        do {
            try await directory.write(theme)
            saveError = nil
        } catch {
            saveError = error
        }
    }

    private static func sorted(_ themes: [Theme]) -> [Theme] {
        themes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
