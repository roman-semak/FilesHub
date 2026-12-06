import Foundation
import Testing
@testable import Features

/// Leftover matching on a fake home folder in the temp directory.
struct LeftoverScannerTests {
    let fake: FakeHome
    let app: AppBundleInfo

    init() throws {
        fake = try FakeHome()
        app = AppBundleInfo(
            url: fake.applications.appending(path: "Notes.app"),
            bundleIdentifier: "com.example.Notes",
            name: "Notes",
            teamIdentifier: "ABCDE12345"
        )
    }

    private func scan() async throws -> [String: Leftover] {
        let found = try await fake.scanner.scan(app)
        return Dictionary(uniqueKeysWithValues: found.map { (
            $0.location.relativePath + "/" + $0.url.lastPathComponent,
            $0
        ) })
    }

    @Test func findsExactPrefixedGroupAndProbableItems() async throws {
        try fake.plant("Application Support/com.example.Notes")
        try fake.plant("Caches/com.example.Notes")
        try fake.plant("Preferences/com.example.Notes.plist", file: true)
        try fake.plant("Preferences/ByHost/com.example.Notes.0F1E2D3C-AAAA-BBBB-CCCC-112233445566.plist", file: true)
        try fake.plant("Containers/com.example.Notes.ShareExtension")
        try fake.plant("Group Containers/ABCDE12345.com.example.Notes")
        try fake.plant("Group Containers/ABCDE12345.shared")
        try fake.plant("Saved Application State/com.example.Notes.savedState")
        try fake.plant("Cookies/com.example.Notes.binarycookies", file: true)
        try fake.plant("Application Support/Notes")
        try fake.plant("Logs/notes-sync")

        let found = try await scan()
        #expect(found["Application Support/com.example.Notes"]?.match == .exact)
        #expect(found["Caches/com.example.Notes"]?.match == .exact)
        #expect(found["Preferences/com.example.Notes.plist"]?.match == .exact)
        #expect(found["Preferences/ByHost/com.example.Notes.0F1E2D3C-AAAA-BBBB-CCCC-112233445566.plist"]?
            .match == .exact)
        #expect(found["Containers/com.example.Notes.ShareExtension"]?.match == .related)
        #expect(found["Group Containers/ABCDE12345.com.example.Notes"]?.match == .exact)
        #expect(found["Group Containers/ABCDE12345.shared"]?.match == .probable, "a vendor's shared group")
        #expect(found["Saved Application State/com.example.Notes.savedState"]?.match == .exact)
        #expect(found["Cookies/com.example.Notes.binarycookies"]?.match == .exact)
        #expect(found["Application Support/Notes"]?.match == .probable)
        #expect(found["Logs/notes-sync"]?.match == .probable)
    }

    @Test func similarNamesAndOtherAppsDoNotMatch() async throws {
        try fake.plant("Application Support/NotesPlus")
        try fake.plant("Application Support/MyNotes")
        try fake.plant("Caches/com.example.NotesPlus")
        try fake.plant("Preferences/com.example.Notesy.plist", file: true)
        try fake.plant("Preferences/com.apple.Notes.plist", file: true)
        try fake.plant("Group Containers/ZZZZZ99999.com.example.Notes.fake")
        try fake.plant("Containers/com.other.App")
        #expect(try await scan().isEmpty)
    }

    @Test func probableItemsStartUncheckedAndSystemItemsAreNeverRemovable() async throws {
        try fake.plant("Caches/com.example.Notes")
        try fake.plant("Application Support/Notes Backup")
        try fake.plantSystem("Application Support/com.example.Notes")
        try fake.plantSystem("LaunchDaemons/com.example.Notes.helper.plist", file: true)
        let found = try await scan()
        #expect(found["Caches/com.example.Notes"]?.isCheckedByDefault == true)
        #expect(found["Application Support/Notes Backup"]?.isCheckedByDefault == false)
        let system = try await fake.scanner.scan(app).filter { $0.location.scope == .system }
        #expect(system.count == 2)
        #expect(system.allSatisfy { !$0.isRemovable && !$0.isCheckedByDefault })
    }

    @Test func launchAgentsMatchByLabelOrProgram() async throws {
        let program = app.url.appending(path: "Contents/MacOS/Notes").path
        try fake.plant(
            "LaunchAgents/io.vendor.updater.plist", file: true,
            data: FakeHome.launchdPlist(label: "io.vendor.updater", program: program)
        )
        try fake.plant(
            "LaunchAgents/agent.plist", file: true,
            data: FakeHome.launchdPlist(label: "com.example.Notes.agent", program: "/usr/bin/true")
        )
        try fake.plant(
            "LaunchAgents/io.other.plist", file: true,
            data: FakeHome.launchdPlist(label: "io.other", program: "/Applications/NotesPlus.app/Contents/MacOS/x")
        )
        let found = try await scan()
        #expect(found["LaunchAgents/io.vendor.updater.plist"]?.match == .exact)
        #expect(found["LaunchAgents/agent.plist"]?.match == .exact)
        #expect(found["LaunchAgents/io.other.plist"] == nil)
    }

    @Test func wholeWordMatching() {
        #expect(LeftoverMatcher.containsWord("Notes", in: "Notes"))
        #expect(LeftoverMatcher.containsWord("Notes", in: "my notes (old)"))
        #expect(LeftoverMatcher.containsWord("Notes", in: "Notes_cache"))
        #expect(!LeftoverMatcher.containsWord("Notes", in: "NotesPlus"))
        #expect(!LeftoverMatcher.containsWord("Notes", in: "Footnotes"))
        #expect(!LeftoverMatcher.containsWord("Notes", in: "Notes2"))
    }

    @Test func sizesAreComputed() async throws {
        let folder = try fake.plant("Caches/com.example.Notes")
        #expect(await LeftoverScanner.size(of: folder) >= 10000)
    }

    @Test func missingLibraryFoldersAreFine() async throws {
        #expect(try await fake.scanner.scan(app).isEmpty)
    }
}

/// Reading app bundles and the refusal rules.
struct AppBundleInfoTests {
    let fake: FakeHome

    init() throws {
        fake = try FakeHome()
    }

    @Test func readsInfoPlist() async throws {
        let url = try fake.makeApp("Notes Pro.app", plist: [
            "CFBundleIdentifier": "com.example.Notes",
            "CFBundleName": "Notes",
            "CFBundleDisplayName": "Notes Pro",
            "CFBundleExecutable": "NotesExec",
            "CFBundleShortVersionString": "2.1",
        ])
        let info = try await AppBundleInfo.load(from: url, readsSignature: false)
        #expect(info.bundleIdentifier == "com.example.Notes")
        #expect(info.name == "Notes Pro")
        #expect(info.executable == "NotesExec")
        #expect(info.version == "2.1")
        #expect(info.searchNames == ["Notes Pro", "Notes"])
    }

    @Test func rejectsNonApps() async throws {
        let folder = try fake.plant("Caches/Thing")
        await #expect(throws: UninstallerError.notAnApplication(folder)) {
            try await AppBundleInfo.load(from: folder, readsSignature: false)
        }
        let noID = try fake.makeApp("Bad.app", plist: ["CFBundleName": "Bad"])
        await #expect(throws: UninstallerError.missingBundleIdentifier(noID)) {
            try await AppBundleInfo.load(from: noID, readsSignature: false)
        }
    }

    @Test func refusalRules() {
        func check(_ id: String, path: String = "/Applications/X.app", running: Bool = false) -> UninstallRefusal? {
            let app = AppBundleInfo(url: URL(fileURLWithPath: path), bundleIdentifier: id, name: "X")
            return UninstallRefusal.check(
                app,
                ownBundleIdentifier: "app.dualpane.DualPane",
                ownBundleURL: URL(fileURLWithPath: "/Applications/DualPane.app"),
                isRunning: running
            )
        }
        #expect(check("com.apple.Notes") == .appleApp(name: "X"))
        #expect(check("COM.APPLE.Safari") == .appleApp(name: "X"))
        #expect(check("com.example.tool", path: "/System/Applications/X.app") == .systemApp(name: "X"))
        #expect(check("app.dualpane.DualPane") == .isSelf(name: "X"))
        #expect(check("com.example.copy", path: "/Applications/DualPane.app") == .isSelf(name: "X"))
        #expect(check("com.example.Notes", running: true) == .isRunning(name: "X"))
        #expect(check("com.apple.Notes", running: true) == .appleApp(name: "X"), "never 'quit it' for Apple apps")
        #expect(check("com.example.Notes") == nil)
    }
}
