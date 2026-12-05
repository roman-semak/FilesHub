import Core
import VFS

extension PaneViewModel {
    /// Computes sizes of the selected folders, or of every folder in the pane if no folder is
    /// selected. Each size appears as soon as its folder is done. Navigating away cancels the work.
    func calculateFolderSizes() {
        let folders = snapshot.rows.filter { $0.kind == .directory }
        let selected = folders.filter { selectedPaths.contains($0.path) }
        let targets = (selected.isEmpty ? folders : selected).map(\.path)
        guard !targets.isEmpty else { return }

        sizeTask?.cancel()
        let gen = generation
        let pipeline = pipeline
        let provider = provider
        isCalculatingSizes = true
        sizeTask = Task {
            for folder in targets {
                // A folder that vanished or can't be read just keeps "—".
                let usage = try? await provider.usage(of: folder)
                guard gen == generation, !Task.isCancelled else { return }
                if let usage {
                    await pipeline.setFolderSize(usage.bytes, for: folder)
                    await publishRows(gen: gen, pipeline: pipeline)
                }
            }
            if gen == generation {
                isCalculatingSizes = false
            }
        }
    }
}
