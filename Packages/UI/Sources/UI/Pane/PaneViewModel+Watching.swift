import Core
import VFS

/// Live refresh: file system events are collected for `debounce`, then only the changed paths are
/// `stat`ed and merged, so the table gets a small incremental diff instead of a reload.
extension PaneViewModel {
    func startWatching(_ target: VFSPath, gen: Int) {
        guard let events = provider.watch(target) else { return }
        // `weak self`: this loop lives as long as the folder is open and must not keep the model alive.
        watchTask = Task { [weak self] in
            for await event in events {
                guard let self, gen == generation else { return }
                enqueue(event, gen: gen)
            }
        }
    }

    func enqueue(_ event: ChangeEvent, gen: Int) {
        pendingEvents.insert(event)
        guard flushTask == nil else { return }
        let debounce = debounce
        flushTask = Task {
            try? await Task.sleep(for: debounce)
            await self.flush(gen)
        }
    }

    private func flush(_ gen: Int) async {
        flushTask = nil
        let events = pendingEvents
        pendingEvents = []
        guard gen == generation, !Task.isCancelled, !events.isEmpty else { return }
        // Git status follows file changes, with its own (longer) debounce: `git status` is costly.
        refreshGitStatus(gen: gen, after: gitRefreshDelay)

        let needsRescan = events.count > Self.maxEventsPerFlush || events.contains {
            if case .rescanNeeded = $0 {
                return true
            }
            return false
        }
        if needsRescan {
            await relist(gen)
            return
        }

        var upserts: [FileItem] = []
        var removals: [VFSPath] = []
        for changed in Set(events.compactMap(\.path)) {
            do {
                try await upserts.append(provider.stat(changed))
            } catch VFSError.notFound {
                removals.append(changed)
            } catch {
                // A file we can't stat (e.g. permissions changed) is dropped rather than shown stale.
                removals.append(changed)
            }
        }
        guard gen == generation else { return }
        let pipeline = pipeline
        await pipeline.apply(upserts: upserts, removals: removals)
        await publishRows(gen: gen, pipeline: pipeline)
    }
}

extension ChangeEvent {
    /// The affected path, or `nil` for ``rescanNeeded(_:)``.
    var path: VFSPath? {
        switch self {
        case let .created(path), let .modified(path), let .removed(path): path
        case .rescanNeeded: nil
        }
    }
}
