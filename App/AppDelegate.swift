import AppKit
import UI

/// AppKit hooks SwiftUI's `App` doesn't offer. Here: don't lose remote-edit changes on quit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once the remote services exist (see `DualPaneApp`).
    var remoteEdits: RemoteEditsModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let remoteEdits = remoteEdits
        // Checking and uploading are async: answer "later", then reply when we know.
        Task { @MainActor in
            // Unsaved built-in editors first: the user may cancel the quit there.
            guard await ViewerCenter.reviewUnsavedEditors() else {
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            let mayQuit = await remoteEdits?.prepareToQuit() ?? true
            sender.reply(toApplicationShouldTerminate: mayQuit)
        }
        return .terminateLater
    }
}
