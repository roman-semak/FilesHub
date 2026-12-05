import Core
import os
import VFS

/// Tree mode: folders can be expanded in place, like Finder's list view. Expanded children are
/// listed once, then kept current by their own watcher. Everything resets when the pane navigates.
extension PaneViewModel {
    /// Expands `folder` (a folder row in this pane) and loads its entries.
    public func expand(_ folder: VFSPath) {
        guard !expandedPaths.contains(folder),
              snapshot.rows.contains(where: { $0.path == folder && $0.kind == .directory })
        else { return }
        expandedPaths.insert(folder)
        let gen = generation
        let pipeline = pipeline
        Task {
            await loadChildren(of: folder, gen: gen, pipeline: pipeline)
            await publishRows(gen: gen, pipeline: pipeline)
        }
        watchChildren(of: folder, gen: gen)
    }

    /// Collapses `folder` and everything expanded inside it. A cursor inside moves to `folder`.
    public func collapse(_ folder: VFSPath) {
        guard expandedPaths.contains(folder) else { return }
        let collapsed = expandedPaths.filter { $0.hasPrefix(folder) }
        expandedPaths.subtract(collapsed)
        for path in collapsed {
            childWatchTasks.removeValue(forKey: path)?.cancel()
        }
        if let cursor, cursor != folder, cursor.hasPrefix(folder) {
            moveCursor(to: folder)
        }
        let gen = generation
        let pipeline = pipeline
        Task {
            await pipeline.removeChildren(of: folder)
            await publishRows(gen: gen, pipeline: pipeline)
        }
    }

    /// Expands or collapses `folder` (disclosure-triangle click).
    public func toggleExpanded(_ folder: VFSPath) {
        if expandedPaths.contains(folder) {
            collapse(folder)
        } else {
            expand(folder)
        }
    }

    func expandCursor() {
        guard let item = cursorItem, item.kind == .directory else { return }
        expand(item.path)
    }

    /// Finder's ←: collapse an expanded folder, otherwise jump to the enclosing expanded folder.
    func collapseCursor() {
        guard let cursor else { return }
        if expandedPaths.contains(cursor) {
            collapse(cursor)
        } else if let parent = cursor.parent, parent != path {
            moveCursor(to: parent)
        }
    }

    /// Re-lists every expanded folder (after a rescan of the pane).
    func reloadExpandedChildren(gen: Int, pipeline: RowPipeline) async {
        for folder in expandedPaths {
            await loadChildren(of: folder, gen: gen, pipeline: pipeline)
        }
    }

    private func loadChildren(of folder: VFSPath, gen: Int, pipeline: RowPipeline) async {
        do {
            let entries = try await provider.listAll(folder)
            guard gen == generation, expandedPaths.contains(folder) else { return }
            await pipeline.setChildren(entries, of: folder)
        } catch {
            // The folder vanished or can't be read: show it collapsed rather than half-open.
            guard gen == generation else { return }
            expandedPaths.remove(folder)
            Logger.pane.info("Couldn't expand a folder: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func watchChildren(of folder: VFSPath, gen: Int) {
        guard let events = provider.watch(folder) else { return }
        // `weak self`: like the pane's own watcher, this must not keep the model alive.
        childWatchTasks[folder] = Task { [weak self] in
            for await event in events {
                guard let self, gen == generation else { return }
                if case .rescanNeeded = event {
                    await loadChildren(of: folder, gen: gen, pipeline: pipeline)
                    await publishRows(gen: gen, pipeline: pipeline)
                } else {
                    enqueue(event, gen: gen)
                }
            }
        }
    }

    private func moveCursor(to target: VFSPath) {
        selectedPaths = [target]
        cursor = target
        selectionRequest += 1
    }
}
