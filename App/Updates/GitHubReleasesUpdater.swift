import Features
import Foundation
import os

/// Checks the repository's latest GitHub release when the user picks "Check for Updates…" and shows
/// the result. It replaces Sparkle (ADR 0002, amendment): no download, no installer, no background polling.
///
/// `@MainActor` because it drives AppKit alerts. The network request itself runs off the main thread:
/// `await` suspends this actor while `URLSession` works, so the UI is never blocked.
@MainActor
final class GitHubReleasesUpdater: UpdaterService {
    /// Info.plist key holding the `owner/name` of the repository that publishes releases.
    /// Add it to `project.yml` (`info.properties`); without it the menu item stays disabled.
    static let repositoryInfoKey = "DPUpdateRepository"

    private let checker: UpdateChecker?
    private let presenter: any UpdateResultPresenting
    private var isChecking = false

    /// Creates an updater. A nil `checker` means updates are not configured, so the menu item is disabled.
    init(checker: UpdateChecker?, presenter: any UpdateResultPresenting = UpdateAlertPresenter()) {
        self.checker = checker
        self.presenter = presenter
    }

    /// Builds the updater from the app bundle's Info.plist (`DPUpdateRepository`, `CFBundleShortVersionString`).
    static func live(bundle: Bundle = .main) -> GitHubReleasesUpdater {
        let repository = (bundle.object(forInfoDictionaryKey: repositoryInfoKey) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard !repository.isEmpty else {
            Logger.app.info("Update check disabled: Info.plist has no \(repositoryInfoKey, privacy: .public)")
            return GitHubReleasesUpdater(checker: nil)
        }
        return GitHubReleasesUpdater(checker: UpdateChecker(repository: repository, currentVersion: version))
    }

    var canCheckForUpdates: Bool {
        checker != nil
    }

    func checkForUpdates() {
        guard let checker, !isChecking else { return }
        isChecking = true
        // A Task started from a @MainActor method stays on the main actor; only the awaited work leaves it.
        Task {
            defer { isChecking = false }
            do {
                try await presenter.present(.success(checker.check()))
            } catch is CancellationError {
                return
            } catch {
                presenter.present(.failure(error))
            }
        }
    }
}
