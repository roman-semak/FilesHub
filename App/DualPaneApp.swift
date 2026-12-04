import os
import SwiftUI

/// App entry point. It is kept thin: it builds the dependencies and hands them to the views.
@main
struct DualPaneApp: App {
    /// Constructor injection target for the update mechanism. NoopUpdater until Sparkle is approved (ADR 0002).
    private let updater: any UpdaterService = NoopUpdater()

    init() {
        Logger.app.info("DualPane launched")
    }

    var body: some Scene {
        WindowGroup {
            MainWindowView()
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button(String(localized: "Check for Updates…")) {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
        }
    }
}
