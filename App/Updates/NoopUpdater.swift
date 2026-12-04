import os

/// Placeholder used until Sparkle is added (pending approval, see ADR 0002). It does nothing.
@MainActor
struct NoopUpdater: UpdaterService {
    var canCheckForUpdates: Bool {
        false
    }

    func checkForUpdates() {
        Logger.app.debug("Update check requested, but no updater is configured")
    }
}
