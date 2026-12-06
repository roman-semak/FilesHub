import Core
import Features

/// Git status of the pane's folder: read when a folder is listed, and again after file changes.
extension PaneViewModel {
    /// Asks for the Git status after `delay`, replacing (and cancelling) a request in flight.
    /// Cancelling stops the `git` process. Does nothing when the pane has no ``gitStatusSource``.
    func refreshGitStatus(gen: Int, after delay: Duration = .zero) {
        guard let source = gitStatusSource else { return }
        gitTask?.cancel()
        let folder = path
        gitTask = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            let status = await source.status(of: folder)
            guard gen == self.generation, !Task.isCancelled else { return }
            // Assign only on change: every assignment of an observed property re-renders the pane.
            if status != self.gitStatus {
                self.gitStatus = status
            }
        }
    }
}
