import Core
import Operations
import VFS

/// Turns a ``CompareResult`` into a ``SyncPlan`` for a mode (M5 step A). Pure: it reads only the
/// result and the providers' capabilities, and touches no file.
///
/// Rules:
/// - **update** copies what is only on, or newer on, the source side.
/// - **mirror** also replaces files that differ or are newer on the destination, and deletes what is
///   only on the destination: to the Trash when the provider has one, else flagged as permanent.
/// - **two-way** copies what is only on, or newer on, either side. It never deletes.
/// - Both changed (``CompareStatus/differs`` on a file) is a conflict in update and two-way modes;
///   a type mismatch or an error is a conflict in every mode. Conflicts are listed, never acted on.
public enum SyncPlanner {
    /// The plan for `result` in `mode`. `direction` is ignored in two-way mode.
    public static func plan(
        _ result: CompareResult,
        mode: SyncMode,
        direction: SyncDirection = .leftToRight
    ) -> SyncPlan {
        var builder = Builder(
            mode: mode,
            source: direction.source,
            trashes: (
                left: result.left.provider.capabilities.contains(.trash),
                right: result.right.provider.capabilities.contains(.trash)
            )
        )
        builder.walk(result.entries, left: result.left.path, right: result.right.path)
        let copies = builder.actions.filter { !$0.isDeletion }
        let deletions = builder.actions.filter(\.isDeletion)
        return SyncPlan(mode: mode, direction: direction, actions: copies + deletions, conflicts: builder.conflicts)
    }

    private struct Builder {
        let mode: SyncMode
        let source: CompareSide
        let trashes: (left: Bool, right: Bool)
        var actions: [SyncAction] = []
        var conflicts: [SyncConflict] = []

        mutating func walk(_ entries: [CompareEntry], left: VFSPath, right: VFSPath) {
            for entry in entries {
                visit(entry, folders: (left, right))
            }
        }

        private mutating func visit(_ entry: CompareEntry, folders: (left: VFSPath, right: VFSPath)) {
            switch entry.status {
            case .same:
                break
            case .leftOnly:
                onlyOn(.left, entry, folders)
            case .rightOnly:
                onlyOn(.right, entry, folders)
            case .leftNewer:
                newer(on: .left, entry, folders)
            case .rightNewer:
                newer(on: .right, entry, folders)
            case .differs:
                if entry.isSharedDirectory, let left = entry.left, let right = entry.right {
                    walk(entry.children, left: left.path, right: right.path)
                } else if mode == .mirror {
                    copy(entry, from: source, folders, kind: .replace(destinationIsNewer: false))
                } else {
                    conflicts.append(SyncConflict(path: entry.path, reason: .bothChanged))
                }
            case .typeMismatch:
                conflicts.append(SyncConflict(path: entry.path, reason: .typeMismatch))
            case let .error(message):
                conflicts.append(SyncConflict(path: entry.path, reason: .error(message)))
            }
        }

        private mutating func onlyOn(
            _ side: CompareSide,
            _ entry: CompareEntry,
            _ folders: (left: VFSPath, right: VFSPath)
        ) {
            if mode == .twoWay || side == source {
                copy(entry, from: side, folders, kind: .copy)
            } else if mode == .mirror, let item = entry.item(on: side) {
                let hasTrash = side == .left ? trashes.left : trashes.right
                actions.append(SyncAction(
                    kind: hasTrash ? .trash : .deletePermanently,
                    side: side,
                    path: entry.path,
                    item: item,
                    destinationFolder: nil
                ))
            }
        }

        private mutating func newer(
            on side: CompareSide,
            _ entry: CompareEntry,
            _ folders: (left: VFSPath, right: VFSPath)
        ) {
            if mode == .twoWay || side == source {
                copy(entry, from: side, folders, kind: .replace(destinationIsNewer: false))
            } else if mode == .mirror {
                copy(entry, from: source, folders, kind: .replace(destinationIsNewer: true))
            }
            // update: the destination is newer, so it stays.
        }

        private mutating func copy(
            _ entry: CompareEntry,
            from side: CompareSide,
            _ folders: (left: VFSPath, right: VFSPath),
            kind: SyncAction.Kind
        ) {
            guard let item = entry.item(on: side) else { return }
            actions.append(SyncAction(
                kind: kind,
                side: side,
                path: entry.path,
                item: item,
                destinationFolder: side == .left ? folders.right : folders.left
            ))
        }
    }
}
