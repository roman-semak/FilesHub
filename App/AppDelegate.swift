import AppKit
import UI

/// AppKit hooks SwiftUI's `App` doesn't offer. Here: don't lose unsaved or remote-edit changes and
/// don't cut off file operations on quit, and unmount Finder disks served by this process.
/// Closing the last window doesn't quit (`WindowGroup`), so it needs no check of its own.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once the remote services exist (see `DualPaneApp`).
    var remoteEdits: RemoteEditsModel?
    /// Folders mounted in Finder (ADR 0017). Set by `DualPaneApp`.
    var mounts: MountsModel?
    /// The file operations of all windows.
    let operations = OperationsRegistry()
    private var isPreparingToQuit = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A second ⌘Q while the first one is still being handled must not ask everything again.
        guard !isPreparingToQuit else { return .terminateCancel }
        isPreparingToQuit = true
        let remoteEdits = remoteEdits
        let mounts = mounts
        let coordinator = QuitCoordinator(operations: operations)
        // Checking, uploading and cancelling are async: answer "later", then reply when we know.
        Task { @MainActor in
            let mayQuit = await coordinator.prepareToQuit(
                reviewEditors: { await ViewerCenter.reviewUnsavedEditors() },
                reviewRemoteEdits: { await remoteEdits?.prepareToQuit() ?? true },
                // The servers stop with the app; a mount left behind would hang Finder until it gives up.
                unmount: { await mounts?.unmountAll() }
            )
            isPreparingToQuit = false
            sender.reply(toApplicationShouldTerminate: mayQuit)
        }
        return .terminateLater
    }
}
