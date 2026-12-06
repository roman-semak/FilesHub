import Foundation
import Observation

/// State of the welcome window: a small state machine over ``OnboardingPage``.
///
/// `start()` → `welcome` → … → `tour` → `finish()`. `goBack()` stops at the first page,
/// `goForward()` on the last page finishes. `finish()` may come from any page (Escape, Skip, the
/// close button). The keyboard and appearance choices are stored as soon as they are made, and when
/// the user moves past their page, so "Continue" confirms what is shown.
@MainActor
@Observable
public final class OnboardingModel {
    /// System Settings ▸ Privacy & Security ▸ Full Disk Access.
    public static let fullDiskAccessSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")

    /// The page shown.
    public private(set) var page: OnboardingPage = .welcome
    /// The last known Full Disk Access state.
    public private(set) var fullDiskAccess: FullDiskAccessState = .checking
    /// The keyboard style shown as selected.
    public private(set) var keymapChoice: OnboardingKeymapChoice
    /// The appearance shown as selected.
    public private(set) var themeChoice: OnboardingThemeChoice
    /// `true` once the user is done; the window closes itself.
    public private(set) var isFinished = false

    // `@ObservationIgnored` keeps dependencies out of change tracking: they never change.
    @ObservationIgnored private let checker: any FullDiskAccessChecking
    @ObservationIgnored private let keymap: any KeymapPresetChoosing
    @ObservationIgnored private let theme: any ThemeChoosing
    @ObservationIgnored private let schedule: OnboardingSchedule
    @ObservationIgnored private let openURL: @MainActor (URL) -> Void
    /// Set once the window was opened automatically, so a second main window doesn't open it again.
    @ObservationIgnored private var didClaimLaunch = false
    /// Counts checks, so the answer of an older, slower check can't overwrite a newer one.
    @ObservationIgnored private var checkGeneration = 0

    /// Creates the model. Everything that touches the system is injected, so tests use stubs.
    public init(
        checker: any FullDiskAccessChecking,
        keymap: any KeymapPresetChoosing,
        theme: any ThemeChoosing,
        schedule: OnboardingSchedule,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        self.checker = checker
        self.keymap = keymap
        self.theme = theme
        self.schedule = schedule
        self.openURL = openURL
        keymapChoice = keymap.keymapChoice ?? .totalCommander
        themeChoice = theme.themeChoice ?? .system
    }

    /// `true` if there is a page before this one.
    public var canGoBack: Bool {
        page.previous != nil
    }

    /// `true` on the last page, where "Continue" becomes "Get Started".
    public var isLastPage: Bool {
        page.next == nil
    }

    /// Resets to the first page, re-reads the stored choices and checks Full Disk Access.
    /// Called each time the window opens.
    public func start() async {
        page = .welcome
        isFinished = false
        keymapChoice = keymap.keymapChoice ?? keymapChoice
        themeChoice = theme.themeChoice ?? themeChoice
        await refreshFullDiskAccess()
    }

    /// Answers whether the window should open by itself now: once per major version, and only for
    /// the first main window of this launch. Records it as shown when it answers `true`.
    public func claimLaunchPresentation() -> Bool {
        guard !didClaimLaunch, schedule.isDue else { return false }
        didClaimLaunch = true
        schedule.markShown()
        return true
    }

    /// The next page; on the last page, finishes.
    public func goForward() {
        commitChoice(on: page)
        guard let next = page.next else {
            finish()
            return
        }
        page = next
    }

    /// The previous page; nothing on the first page.
    public func goBack() {
        guard let previous = page.previous else { return }
        page = previous
    }

    /// Closes the welcome window, from any page.
    public func finish() {
        schedule.markShown()
        isFinished = true
    }

    /// Picks and stores the keyboard style.
    public func select(_ choice: OnboardingKeymapChoice) {
        keymapChoice = choice
        keymap.chooseKeymap(choice)
    }

    /// Picks and stores the appearance.
    public func select(_ choice: OnboardingThemeChoice) {
        themeChoice = choice
        theme.chooseTheme(choice)
    }

    /// Checks Full Disk Access again (on open, on "Check Again" and when the app becomes active).
    public func refreshFullDiskAccess() async {
        checkGeneration += 1
        let generation = checkGeneration
        if fullDiskAccess != .granted {
            fullDiskAccess = .checking
        }
        let state = await checker.check()
        guard generation == checkGeneration else { return }
        fullDiskAccess = state
    }

    /// Opens System Settings at the Full Disk Access list.
    public func openFullDiskAccessSettings() {
        guard let url = Self.fullDiskAccessSettingsURL else { return }
        openURL(url)
    }

    /// Stores the choice shown on `page`, if the page has one.
    private func commitChoice(on page: OnboardingPage) {
        switch page {
        case .keyboard: keymap.chooseKeymap(keymapChoice)
        case .theme: theme.chooseTheme(themeChoice)
        case .welcome, .fullDiskAccess, .tour: break
        }
    }
}
