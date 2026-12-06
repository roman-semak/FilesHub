import AppKit

/// Why a folder couldn't be opened in a terminal.
public enum TerminalError: Error, LocalizedError {
    /// None of the supported terminal apps is installed.
    case noTerminalInstalled
    /// The terminal app didn't open. `underlying` is the system's error.
    case launchFailed(app: String, underlying: any Error)

    public var errorDescription: String? {
        switch self {
        case .noTerminalInstalled:
            String(localized: "No terminal app is installed.", bundle: .module)
        case let .launchFailed(app, _):
            String(localized: "Couldn’t open the folder in \(app).", bundle: .module)
        }
    }

    public var failureReason: String? {
        switch self {
        case .noTerminalInstalled: nil
        case let .launchFailed(_, underlying): underlying.localizedDescription
        }
    }
}

/// Opens a local folder in the user's terminal app.
///
/// The folder is handed to the app as a document (`NSWorkspace.open(_:withApplicationAt:)`), which
/// each supported terminal answers by opening a window in that folder. No shell command is built,
/// so a folder name can never be interpreted as a command. Launch Services and the preference are
/// injected so tests don't open real apps.
@MainActor
public struct TerminalLauncher {
    /// The installed app with a bundle identifier, or `nil`.
    public var applicationURL: (String) -> URL?
    /// Opens a folder (first) with an app (second).
    public var openFolder: (URL, URL) async throws -> Void
    /// The terminal the user picked.
    public var preferred: () -> TerminalApp

    /// Creates a launcher.
    public init(
        applicationURL: @escaping (String) -> URL?,
        openFolder: @escaping (URL, URL) async throws -> Void,
        preferred: @escaping () -> TerminalApp
    ) {
        self.applicationURL = applicationURL
        self.openFolder = openFolder
        self.preferred = preferred
    }

    /// The real system: Launch Services, and the choice saved in `defaults`.
    public static func live(defaults: UserDefaults = .standard) -> TerminalLauncher {
        TerminalLauncher(
            applicationURL: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
            openFolder: { folder, app in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                _ = try await NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: configuration)
            },
            preferred: { TerminalApp.preferred(in: defaults) }
        )
    }

    /// Supported terminals that are installed, in menu order.
    public var installedApps: [TerminalApp] {
        TerminalApp.allCases.filter { applicationURL($0.bundleIdentifier) != nil }
    }

    /// The app to use: the user's choice if installed, else Terminal, else any installed one.
    public func resolve() -> (app: TerminalApp, url: URL)? {
        let candidates = [preferred(), TerminalApp.defaultApp] + TerminalApp.allCases
        for app in candidates {
            if let url = applicationURL(app.bundleIdentifier) {
                return (app, url)
            }
        }
        return nil
    }

    /// Opens `folder` (a local folder URL) in the resolved terminal.
    public func open(_ folder: URL) async throws(TerminalError) {
        guard let (app, url) = resolve() else { throw .noTerminalInstalled }
        do {
            try await openFolder(folder, url)
        } catch {
            throw .launchFailed(app: app.displayName, underlying: error)
        }
    }
}
