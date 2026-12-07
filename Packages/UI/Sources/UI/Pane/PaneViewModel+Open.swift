import Core
import VFS

/// Opening a row (Return, double-click): folders are entered, files are handed to the app.
public extension PaneViewModel {
    /// Opens a row: folders are entered, files go to ``onOpenFile``. Symlinks are entered if they
    /// point to a folder.
    func open(_ item: FileItem) {
        switch item.kind {
        case .directory:
            enter(item)
        case .symlink:
            let gen = generation
            Task {
                let isFolder = await self.isListable(item.path)
                guard gen == self.generation else { return }
                if isFolder {
                    self.enter(item)
                } else {
                    self.onOpenFile?(item)
                }
            }
        case .file, .other:
            // The window may open it as an archive (browsed like a folder) instead.
            if onOpenArchive?(self, item) != true {
                onOpenFile?(item)
            }
        }
    }
}

private extension PaneViewModel {
    /// Goes into a folder row. A results pane is flat and read-only, so it shows the real folder
    /// in place of the results instead (Backspace then returns to the folder before the search).
    func enter(_ folder: FileItem) {
        if isResultsList, let onLeaveResults {
            onLeaveResults(self, folder.path, nil)
        } else {
            navigate(to: folder.path)
        }
    }

    func isListable(_ target: VFSPath) async -> Bool {
        do {
            for try await _ in provider.list(target) {
                break
            }
            return true
        } catch {
            return false
        }
    }
}
