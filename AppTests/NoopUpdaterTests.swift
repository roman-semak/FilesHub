import Testing
@testable import DualPane

@MainActor
struct NoopUpdaterTests {
    @Test func noopUpdaterIsDisabled() {
        let updater: any UpdaterService = NoopUpdater()
        #expect(!updater.canCheckForUpdates)
        updater.checkForUpdates() // must not crash
    }
}
