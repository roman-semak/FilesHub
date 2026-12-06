import Foundation
import Testing
@testable import Features

/// The store on a temp Themes folder and a private `UserDefaults` suite.
@MainActor
struct ThemeStoreTests {
    private let folder: URL
    private let defaults: UserDefaults

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "ThemeStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: "ThemeStoreTests-\(UUID().uuidString)"))
    }

    private func makeStore() -> ThemeStore {
        // Tests delete for real inside the temp folder instead of filling the user's Trash.
        let directory = ThemeDirectory(url: folder) { try FileManager.default.removeItem(at: $0) }
        return ThemeStore(directory: directory, defaults: defaults, saveDelay: .milliseconds(10))
    }

    private func writeFile(_ name: String, _ json: String) throws {
        try Data(json.utf8).write(to: folder.appending(path: name))
    }

    @Test func builtInsAreAlwaysThereAndFollowSystemIsTheDefault() async {
        let store = makeStore()
        await store.reload()
        #expect(store.themes.map(\.id) == ["builtin.system", "builtin.light", "builtin.dark"])
        #expect(store.selectedTheme == .followSystem)
        #expect(store.issues.isEmpty)
        #expect(Theme.builtIns.allSatisfy { $0.colors.isAllSystem }, "built-ins use system colors only")
    }

    @Test func invalidFilesAreReportedAndSkipped() async throws {
        try writeFile("Good.json", #"{"name": "Good", "base": "light"}"#)
        try writeFile("Broken.json", "{ nope")
        try writeFile("BadColor.json", #"{"colors": {"text": "blue"}}"#)
        try writeFile("builtin.dark.json", "{}")
        try writeFile("notes.txt", "ignored")
        let store = makeStore()
        await store.reload()
        #expect(store.userThemes.map(\.id) == ["Good"])
        #expect(store.issues.map(\.fileName) == ["BadColor.json", "Broken.json", "builtin.dark.json"])
        let badColor = try #require(store.issues.first)
        #expect(badColor.message.contains("colors.text"))
    }

    @Test func nameDefaultsToTheFileName() async throws {
        try writeFile("Nameless.json", "{}")
        let store = makeStore()
        await store.reload()
        #expect(store.userThemes.first?.name == "Nameless")
    }

    @Test func selectionIsRemembered() async throws {
        try writeFile("Mine.json", #"{"name": "Mine"}"#)
        let store = makeStore()
        await store.reload()
        store.select("Mine")
        let again = makeStore()
        await again.reload()
        #expect(again.selectedID == "Mine")
        #expect(again.selectedTheme.name == "Mine")
    }

    @Test func onboardingChoiceCountsUntilAThemeIsPicked() async {
        defaults.set("dark", forKey: ThemeStore.onboardingAppearanceKey)
        let store = makeStore()
        #expect(store.selectedTheme == .dark)
        defaults.set("light", forKey: ThemeStore.onboardingAppearanceKey)
        await store.reload()
        #expect(store.selectedTheme == .light)
        store.select(Theme.followSystem.id)
        defaults.set("dark", forKey: ThemeStore.onboardingAppearanceKey)
        await store.reload()
        #expect(store.selectedTheme == .followSystem, "an explicit choice wins")
    }

    @Test func duplicateEditAndDelete() async throws {
        let store = makeStore()
        await store.reload()
        let copy = try await store.duplicate(.dark, name: "Night")
        #expect(copy.id == "Night")
        #expect(!copy.isBuiltIn)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Night.json").path))

        var edited = copy
        edited.colors[.text] = .custom(RGBAColor(red: 1, green: 0, blue: 0))
        try store.update(edited)
        #expect(store.theme(id: "Night") == edited, "in memory at once")
        await store.flush()
        let reloaded = makeStore()
        await reloaded.reload()
        #expect(reloaded.theme(id: "Night")?.colors[.text] == edited.colors[.text])

        store.select("Night")
        try await store.delete(id: "Night")
        #expect(store.theme(id: "Night") == nil)
        #expect(store.selectedID == Theme.followSystem.id)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Night.json").path))
    }

    @Test func builtInsAreReadOnly() async {
        let store = makeStore()
        await #expect(throws: ThemeError.builtInIsReadOnly) { try await store.delete(id: Theme.dark.id) }
        #expect(throws: ThemeError.builtInIsReadOnly) { try store.update(.light) }
    }

    @Test func reloadPicksUpChangedFiles() async throws {
        try writeFile("Live.json", #"{"name": "Live", "density": "compact"}"#)
        let store = makeStore()
        await store.reload()
        #expect(store.theme(id: "Live")?.density == .compact)

        try writeFile("Live.json", #"{"name": "Live", "density": "comfortable"}"#)
        try writeFile("New.json", #"{"name": "New"}"#)
        await store.reload()
        #expect(store.theme(id: "Live")?.density == .comfortable)
        #expect(store.theme(id: "New") != nil)

        try FileManager.default.removeItem(at: folder.appending(path: "Live.json"))
        try writeFile("New.json", "broken")
        await store.reload()
        #expect(store.userThemes.isEmpty)
        #expect(store.issues.map(\.fileName) == ["New.json"])
    }

    @Test func missingFolderMeansNoUserThemes() async {
        let directory = ThemeDirectory(url: folder.appending(path: "absent"))
        let store = ThemeStore(directory: directory, defaults: defaults)
        await store.reload()
        #expect(store.userThemes.isEmpty)
        #expect(store.issues.isEmpty)
    }
}
