import Core
import VFS

/// Provider notes on rows (``AnnotatingProvider``), e.g. Google Drive's duplicate names.
extension PaneViewModel {
    /// Asks the provider for notes on the rows now shown, replacing the previous request.
    ///
    /// Costs nothing for providers without ``ProviderCapabilities/annotations``: the capability
    /// check returns before any work. The UI only knows the protocol, never a concrete provider.
    func refreshAnnotations(gen: Int) {
        guard provider.capabilities.contains(.annotations),
              let annotator = provider as? any AnnotatingProvider
        else { return }
        let rows = snapshot.rows
        annotationTask?.cancel()
        annotationTask = Task {
            let notes = await annotator.annotations(for: rows)
            guard gen == self.generation, !Task.isCancelled else { return }
            // Assign only on change: every assignment of an observed property re-renders the pane.
            if notes != self.annotations {
                self.annotations = notes
            }
        }
    }
}
