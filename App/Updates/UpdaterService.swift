/// Abstraction over the auto-update mechanism, so Sparkle stays behind one seam and tests can fake it.
@MainActor
protocol UpdaterService {
    /// Whether the "Check for Updates…" menu item is enabled.
    var canCheckForUpdates: Bool { get }
    /// Starts a user-initiated update check.
    func checkForUpdates()
}
