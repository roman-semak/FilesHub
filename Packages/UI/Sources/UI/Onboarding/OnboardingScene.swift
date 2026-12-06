import AppKit
import SwiftUI

/// The welcome window as a scene. Add it to the app's `body`, together with ``OnboardingCommands``
/// and `presentsOnboardingAtLaunch(_:)` on the main window.
public struct OnboardingScene: Scene {
    /// The scene id `openWindow(id:)` uses.
    public static let windowID = "onboarding"

    private let model: OnboardingModel

    /// Creates the scene around the app's one onboarding model.
    public init(model: OnboardingModel) {
        self.model = model
    }

    public var body: some Scene {
        // `Window` (not `WindowGroup`) is a single-instance window: opening it again brings it to the front.
        Window(String(localized: "Welcome to DualPane", bundle: .module), id: Self.windowID) {
            OnboardingView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

/// Help ▸ Welcome to DualPane… reopens the welcome window.
public struct OnboardingCommands: Commands {
    /// `openWindow` opens a scene by id; `Commands` can read the environment like views do.
    @Environment(\.openWindow) private var openWindow

    /// Creates the commands.
    public init() {}

    public var body: some Commands {
        CommandGroup(after: .help) {
            Button(String(localized: "Welcome to DualPane…", bundle: .module)) {
                openWindow(id: OnboardingScene.windowID)
            }
        }
    }
}

public extension View {
    /// Opens the welcome window when this view first appears, if it is due for this major version
    /// (see ``OnboardingSchedule``). Put it on the main window.
    func presentsOnboardingAtLaunch(_ model: OnboardingModel) -> some View {
        modifier(OnboardingLaunchPresenter(model: model))
    }
}

/// A `ViewModifier` because only a view can read `openWindow` from the environment.
private struct OnboardingLaunchPresenter: ViewModifier {
    let model: OnboardingModel
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            if model.claimLaunchPresentation() {
                openWindow(id: OnboardingScene.windowID)
            }
        }
    }
}

public extension OnboardingModel {
    /// The model the app uses: the real Full Disk Access probe, `UserDefaults.standard`, the app's
    /// version from `bundle`, and System Settings opened through `NSWorkspace`.
    static func live(defaults: UserDefaults = .standard, bundle: Bundle = .main) -> OnboardingModel {
        let preferences = UserDefaultsOnboardingPreferences(defaults: defaults)
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return OnboardingModel(
            checker: ProbingFullDiskAccessChecker(),
            keymap: preferences,
            theme: preferences,
            schedule: OnboardingSchedule(defaults: defaults, appVersion: version),
            openURL: { _ = NSWorkspace.shared.open($0) }
        )
    }
}
