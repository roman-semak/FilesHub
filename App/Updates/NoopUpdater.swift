import os

/// An updater that does nothing, for tests and previews. The app uses `GitHubReleasesUpdater`.
@MainActor
struct NoopUpdater: UpdaterService {
    var canCheckForUpdates: Bool {
        false
    }

    func checkForUpdates() {
        Logger.app.debug("Update check requested, but no updater is configured")
    }
}
