import AppKit
import Foundation
import UniformTypeIdentifiers

/// What the uninstaller needs from the system: whose `Library` to search, which apps run, and an
/// "open" panel. Injected so tests use a temporary fake home and never the real one.
public struct UninstallerEnvironment: Sendable {
    /// The home folder whose `~/Library` is searched.
    public var home: URL
    /// The system `Library`, listed read-only; `nil` to skip it.
    public var systemLibrary: URL?
    /// DualPane's own bundle id and bundle, which are never uninstalled.
    public var ownBundleIdentifier: String?
    /// DualPane's own bundle.
    public var ownBundleURL: URL?
    /// Whether the code signature is read (for the team id of group containers).
    public var readsSignature: Bool
    /// Whether an app with this bundle id is running.
    public var isRunning: @MainActor @Sendable (String) -> Bool
    /// Asks a running app to quit (it may still ask the user to save).
    public var quit: @MainActor @Sendable (String) -> Void
    /// Lets the user pick an app; `nil` when cancelled.
    public var chooseApp: @MainActor @Sendable () async -> URL?

    /// Creates an environment.
    public init(
        home: URL,
        systemLibrary: URL?,
        ownBundleIdentifier: String?,
        ownBundleURL: URL?,
        readsSignature: Bool,
        isRunning: @escaping @MainActor @Sendable (String) -> Bool,
        quit: @escaping @MainActor @Sendable (String) -> Void,
        chooseApp: @escaping @MainActor @Sendable () async -> URL?
    ) {
        self.home = home
        self.systemLibrary = systemLibrary
        self.ownBundleIdentifier = ownBundleIdentifier
        self.ownBundleURL = ownBundleURL
        self.readsSignature = readsSignature
        self.isRunning = isRunning
        self.quit = quit
        self.chooseApp = chooseApp
    }

    /// The real Mac: the user's home, `/Library`, running apps and an open panel on `/Applications`.
    @MainActor public static var live: UninstallerEnvironment {
        UninstallerEnvironment(
            home: FileManager.default.homeDirectoryForCurrentUser,
            systemLibrary: URL(fileURLWithPath: "/Library", isDirectory: true),
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            ownBundleURL: Bundle.main.bundleURL,
            readsSignature: true,
            isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
            quit: { identifier in
                // `terminate()` is a polite quit: the app may ask to save documents, or refuse.
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: identifier) {
                    app.terminate()
                }
            },
            chooseApp: chooseAppWithPanel
        )
    }

    @MainActor
    private static func chooseAppWithPanel() async -> URL? {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose an App to Uninstall", bundle: .module)
        panel.prompt = String(localized: "Choose", bundle: .module)
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        // `begin` with a continuation keeps the main actor free while the panel is up.
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }
}
