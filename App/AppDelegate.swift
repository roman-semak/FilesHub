import AppKit
import UI

/// AppKit hooks SwiftUI's `App` doesn't offer. Here: don't lose remote-edit changes on quit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once the remote services exist (see `DualPaneApp`).
    var remoteEdits: RemoteEditsModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let remoteEdits else { return .terminateNow }
        // Checking and uploading are async: answer "later", then reply when we know.
        Task { @MainActor in
            let mayQuit = await remoteEdits.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: mayQuit)
        }
        return .terminateLater
    }
}
