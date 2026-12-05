import Core

/// Space taken by a folder tree, as computed by ``FileSystemProvider/usage(of:)``.
public struct DirectoryUsage: Equatable, Sendable {
    /// Sum of file sizes in bytes (logical size, like Finder's "size", not blocks on disk).
    public var bytes: Int64 = 0
    /// Number of files and symlinks counted.
    public var files = 0
    /// Number of folders below the root.
    public var folders = 0

    /// Creates an empty usage.
    public init(bytes: Int64 = 0, files: Int = 0, folders: Int = 0) {
        self.bytes = bytes
        self.files = files
        self.folders = folders
    }
}

public extension FileSystemProvider {
    /// Walks the tree under `path` and adds up file sizes. Symlinks count as themselves and are
    /// never followed, so links can't cause loops or double counting.
    ///
    /// Subfolders that can't be listed (no permission) are skipped, like Finder does; their size is
    /// simply missing. Errors on `path` itself are thrown. The walk checks for cancellation between
    /// folders, so a pane can abandon it when the user navigates away.
    func usage(of path: VFSPath) async throws -> DirectoryUsage {
        var usage = DirectoryUsage()
        var pending = [path]
        while let folder = pending.popLast() {
            try Task.checkCancellation()
            do {
                for try await batch in list(folder) {
                    for item in batch {
                        if item.kind == .directory {
                            usage.folders += 1
                            pending.append(item.path)
                        } else {
                            usage.files += 1
                            usage.bytes += item.size ?? 0
                        }
                    }
                }
            } catch let error as VFSError where folder != path && error.isSkippableDuringWalk {
                continue
            }
        }
        return usage
    }
}

private extension VFSError {
    /// Errors that only mean "this subfolder can't be counted", not "the walk failed".
    var isSkippableDuringWalk: Bool {
        switch self {
        case .permissionDenied, .notFound, .notADirectory: true
        default: false
        }
    }
}
