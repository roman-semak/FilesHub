import AppKit
import UI

/// AppKit hooks SwiftUI's `App` doesn't offer. Here: don't lose remote-edit changes on quit, and
/// unmount Finder disks served by this process before it goes away.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once the remote services exist (see `DualPaneApp`).
    var remoteEdits: RemoteEditsModel?
    /// Folders mounted in Finder (ADR 0017). Set by `DualPaneApp`.
    var mounts: MountsModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let remoteEdits = remoteEdits
        let mounts = mounts
        // Checking and uploading are async: answer "later", then reply when we know.
        Task { @MainActor in
            // Unsaved built-in editors first: the user may cancel the quit there.
            guard await ViewerCenter.reviewUnsavedEditors() else {
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            let mayQuit = await remoteEdits?.prepareToQuit() ?? true
            if mayQuit {
                // The servers stop with the app; a mount left behind would hang Finder until it gives up.
                await mounts?.unmountAll()
            }
            sender.reply(toApplicationShouldTerminate: mayQuit)
        }
        return .terminateLater
    }
}
