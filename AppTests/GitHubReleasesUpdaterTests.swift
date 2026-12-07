import Features
import Foundation
import Testing
@testable import DualPane

@MainActor
struct GitHubReleasesUpdaterTests {
    /// Captures what would have been shown to the user.
    @MainActor
    final class RecordingPresenter: UpdateResultPresenting {
        var outcomes: [Result<UpdateCheckResult, any Error>] = []

        func present(_ outcome: Result<UpdateCheckResult, any Error>) {
            outcomes.append(outcome)
        }
    }

    @Test func isDisabledWithoutRepositoryKey() {
        // The test bundle's Info.plist has no DPUpdateRepository key.
        let updater = GitHubReleasesUpdater.live(bundle: Bundle(for: RecordingPresenter.self))
        #expect(!updater.canCheckForUpdates)
        updater.checkForUpdates() // must be a no-op, not a crash
    }

    @Test func isEnabledWithAChecker() {
        let checker = UpdateChecker(repository: "o/r", currentVersion: "1.0.0")
        #expect(GitHubReleasesUpdater(checker: checker).canCheckForUpdates)
    }

    @Test func presentsFailuresWithoutTouchingTheNetwork() async {
        // An invalid repository name fails before any request is made.
        let presenter = RecordingPresenter()
        let checker = UpdateChecker(repository: "not-a-repo", currentVersion: "1.0.0")
        let updater = GitHubReleasesUpdater(checker: checker, presenter: presenter)
        updater.checkForUpdates()
        for _ in 0 ..< 100 where presenter.outcomes.isEmpty {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard case let .failure(error) = presenter.outcomes.first else {
            Issue.record("expected one failure, got \(presenter.outcomes.count) outcome(s)")
            return
        }
        #expect(error as? UpdateError == .invalidRepository("not-a-repo"))
    }
}
