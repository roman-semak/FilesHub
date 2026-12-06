import AppKit
import Core

/// "Open in Terminal" (⌃⌥T): the active pane's folder in the user's terminal app.
public extension DualPaneViewModel {
    /// Whether the pane at `side` shows the local disk, where a ``VFSPath`` is a POSIX path.
    /// Only the app knows which provider that is; it tells us through ``fileURLProvider``.
    func showsLocalDisk(_ side: Side) -> Bool {
        fileURLProvider.map { $0.id == pane(side).provider.id } ?? false
    }

    /// Opens the folder shown in the pane at `side` in a terminal. Beeps for a server or archive.
    ///
    /// It is the pane's folder, not the folder under the cursor: the cursor row always counts as
    /// selected, so "the selected folder" would win almost every time and surprise the user.
    func openInTerminal(from side: Side) {
        guard showsLocalDisk(side) else {
            NSSound.beep()
            return
        }
        let folder = URL(fileURLWithPath: pane(side).path.string, isDirectory: true)
        let launcher = terminal
        Task {
            do throws(TerminalError) {
                try await launcher.open(folder)
            } catch {
                operations.failureMessage = [error.errorDescription, error.failureReason]
                    .compactMap(\.self).joined(separator: "\n\n")
            }
        }
    }
}
