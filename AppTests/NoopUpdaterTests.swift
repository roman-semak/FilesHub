import Testing
@testable import DualPane

@MainActor
@Suite struct NoopUpdaterTests {
    @Test func noopUpdaterIsDisabled() {
        let updater: any UpdaterService = NoopUpdater()
        #expect(!updater.canCheckForUpdates)
        updater.checkForUpdates()  // must not crash
    }
}
