import Foundation
import Testing
@testable import UI

/// A Full Disk Access check that answers whatever the test sets.
private final class StubFullDiskAccess: FullDiskAccessChecking, @unchecked Sendable {
    // `@unchecked Sendable`: the tests touch `state` only from the main actor.
    var state: FullDiskAccessState
    private(set) var checks = 0

    init(_ state: FullDiskAccessState) {
        self.state = state
    }

    func check() async -> FullDiskAccessState {
        checks += 1
        return state
    }
}

/// The welcome window's state machine, its "once per major version" schedule, the Full Disk Access
/// states (stubbed; the real probe is not run against the user's Library) and the stored choices.
/// `UserDefaults` is a private suite per test, removed afterwards.
@MainActor
struct OnboardingTests {
    private let suiteName = "dualpane-onboarding-tests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let checker = StubFullDiskAccess(.denied)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    private func makeModel(version: String? = "1.0.0", opened: OpenedURLs = OpenedURLs()) -> OnboardingModel {
        let preferences = UserDefaultsOnboardingPreferences(defaults: defaults)
        return OnboardingModel(
            checker: checker,
            keymap: preferences,
            theme: preferences,
            schedule: OnboardingSchedule(defaults: defaults, appVersion: version),
            openURL: { opened.urls.append($0) }
        )
    }

    private func cleanUp() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: State machine

    @Test func walksForwardThroughEveryPageAndFinishes() async {
        defer { cleanUp() }
        let model = makeModel()
        await model.start()
        #expect(model.page == .welcome)
        #expect(!model.canGoBack)
        var visited: [OnboardingPage] = [model.page]
        while !model.isLastPage {
            model.goForward()
            visited.append(model.page)
        }
        #expect(visited == OnboardingPage.allCases)
        #expect(!model.isFinished)
        model.goForward()
        #expect(model.isFinished)
        #expect(model.page == .tour)
    }

    @Test func backStopsAtTheFirstPage() {
        defer { cleanUp() }
        let model = makeModel()
        model.goBack()
        #expect(model.page == .welcome)
        model.goForward()
        model.goForward()
        #expect(model.page == .keyboard)
        model.goBack()
        #expect(model.page == .fullDiskAccess)
        #expect(model.canGoBack)
    }

    @Test func finishWorksFromAnyPageAndStartResets() async {
        defer { cleanUp() }
        let model = makeModel()
        model.goForward()
        model.finish()
        #expect(model.isFinished)
        #expect(model.page == .fullDiskAccess)
        await model.start()
        #expect(!model.isFinished)
        #expect(model.page == .welcome)
    }

    // MARK: Shown once per major version

    @Test func showsOnceOnAFreshInstall() {
        defer { cleanUp() }
        #expect(makeModel().claimLaunchPresentation())
        // A second main window in the same launch, and the next launch, don't show it again.
        let next = makeModel()
        #expect(!next.claimLaunchPresentation())
        #expect(defaults.object(forKey: OnboardingSchedule.lastShownMajorVersionKey) as? Int == 1)
    }

    @Test func secondWindowInTheSameLaunchDoesNotReopen() {
        defer { cleanUp() }
        let model = makeModel()
        #expect(model.claimLaunchPresentation())
        defaults.removeObject(forKey: OnboardingSchedule.lastShownMajorVersionKey)
        #expect(!model.claimLaunchPresentation())
    }

    @Test func showsAgainOnlyForANewMajorVersion() {
        defer { cleanUp() }
        #expect(makeModel(version: "1.0.0").claimLaunchPresentation())
        #expect(!makeModel(version: "1.4.2").claimLaunchPresentation())
        #expect(makeModel(version: "2.0").claimLaunchPresentation())
        // A downgrade doesn't show it again.
        #expect(!makeModel(version: "1.9.0").claimLaunchPresentation())
    }

    @Test func versionZeroCountsAsAMajorVersion() {
        defer { cleanUp() }
        #expect(makeModel(version: "0.1.0").claimLaunchPresentation())
        #expect(!makeModel(version: "0.2.0").claimLaunchPresentation())
        #expect(makeModel(version: "1.0.0").claimLaunchPresentation())
    }

    @Test func finishingFromHelpAlsoMarksItShown() {
        defer { cleanUp() }
        let model = makeModel(version: "3.1")
        model.finish()
        #expect(!makeModel(version: "3.1").claimLaunchPresentation())
    }

    @Test(arguments: [
        ("2.0.1", 2), ("3", 3), (" 4 .1", 4), ("beta", 0), ("", 0),
    ])
    func parsesTheMajorVersion(version: String, major: Int) {
        #expect(OnboardingSchedule.majorVersion(of: version) == major)
    }

    @Test func missingVersionCountsAsZero() {
        #expect(OnboardingSchedule.majorVersion(of: nil) == 0)
    }

    // MARK: Full Disk Access

    @Test func checksFullDiskAccessOnStartAndWhenAskedAgain() async {
        defer { cleanUp() }
        let model = makeModel()
        #expect(model.fullDiskAccess == .checking)
        await model.start()
        #expect(model.fullDiskAccess == .denied)
        // The user grants it in System Settings and comes back: the app becomes active again.
        checker.state = .granted
        await model.refreshFullDiskAccess()
        #expect(model.fullDiskAccess == .granted)
        checker.state = .unknown
        await model.refreshFullDiskAccess()
        #expect(model.fullDiskAccess == .unknown)
        #expect(checker.checks == 3)
    }

    @Test func opensTheFullDiskAccessPaneOfSystemSettings() throws {
        defer { cleanUp() }
        let opened = OpenedURLs()
        let model = makeModel(opened: opened)
        model.openFullDiskAccessSettings()
        let url = try #require(opened.urls.first)
        #expect(url.scheme == "x-apple.systempreferences")
        #expect(url.absoluteString.hasSuffix("com.apple.preference.security?Privacy_AllFiles"))
    }

    @Test func probeTreatsMissingFoldersAsUnknownAndReadableOnesAsGranted() async {
        let missing = FileManager.default.temporaryDirectory.appending(path: "dualpane-missing-\(UUID().uuidString)")
        #expect(await ProbingFullDiskAccessChecker(probes: [missing]).check() == .unknown)
        let readable = FileManager.default.temporaryDirectory
        #expect(await ProbingFullDiskAccessChecker(probes: [missing, readable]).check() == .granted)
    }

    @Test func defaultProbesAreTCCProtectedLibraryFolders() {
        let paths = ProbingFullDiskAccessChecker().probes.map(\.path)
        #expect(paths.contains { $0.hasSuffix("/Library/Safari") })
        #expect(paths.contains { $0.hasSuffix("/Library/Mail") })
    }

    // MARK: Choices

    @Test func defaultsToTotalCommanderAndSystemWithoutStoringAnything() {
        defer { cleanUp() }
        let model = makeModel()
        #expect(model.keymapChoice == .totalCommander)
        #expect(model.themeChoice == .system)
        #expect(defaults.string(forKey: UserDefaultsOnboardingPreferences.keymapPresetKey) == nil)
        #expect(defaults.string(forKey: UserDefaultsOnboardingPreferences.themeKey) == nil)
    }

    @Test func selectingStoresTheChoiceUnderTheDocumentedKeys() {
        defer { cleanUp() }
        let model = makeModel()
        model.select(OnboardingKeymapChoice.finderLike)
        model.select(OnboardingThemeChoice.dark)
        #expect(defaults.string(forKey: "keymap.preset") == "finderLike")
        #expect(defaults.string(forKey: "appearance.theme") == "dark")
        model.select(OnboardingKeymapChoice.totalCommander)
        #expect(defaults.string(forKey: "keymap.preset") == "totalCommander")
    }

    @Test func continuingPastAChoicePageConfirmsTheShownChoice() {
        defer { cleanUp() }
        let model = makeModel()
        model.goForward() // → Full Disk Access
        model.goForward() // → Keyboard
        #expect(defaults.string(forKey: "keymap.preset") == nil)
        model.goForward() // → Appearance, confirms Total Commander
        #expect(defaults.string(forKey: "keymap.preset") == "totalCommander")
        model.goForward() // → Tour, confirms System
        #expect(defaults.string(forKey: "appearance.theme") == "system")
    }

    @Test func readsStoredChoicesAndIgnoresUnknownValues() async {
        defer { cleanUp() }
        defaults.set("finderLike", forKey: "keymap.preset")
        defaults.set("sepia", forKey: "appearance.theme")
        let model = makeModel()
        #expect(model.keymapChoice == .finderLike)
        #expect(model.themeChoice == .system)
        // Changed elsewhere (Settings) while the window was closed: reopening shows the new value.
        defaults.set("light", forKey: "appearance.theme")
        await model.start()
        #expect(model.themeChoice == .light)
    }
}

/// Collects the URLs the model asked to open (instead of launching System Settings).
@MainActor
private final class OpenedURLs {
    var urls: [URL] = []
}
