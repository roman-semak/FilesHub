import Core
import Foundation

/// What is at a path on the local disk, as far as repository discovery cares.
public enum GitProbeKind: Sendable, Equatable {
    /// A folder.
    case directory
    /// A regular file (or anything that isn't a folder).
    case file
}

/// Looks at the local disk for repository discovery. Injectable, so tests use a fake tree.
public struct GitFileProbe: Sendable {
    /// What is at a POSIX path, or `nil` if nothing is.
    public var kind: @Sendable (String) -> GitProbeKind?

    /// Creates a probe.
    public init(kind: @escaping @Sendable (String) -> GitProbeKind?) {
        self.kind = kind
    }

    /// The real disk. Symlinks are followed, like Git does.
    public static let local = GitFileProbe { path in
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        return isDirectory.boolValue ? .directory : .file
    }
}

/// A Git working tree found on the local disk.
public struct GitRepository: Sendable, Equatable {
    /// The folder that contains `.git`.
    public let root: VFSPath
    /// `true` when `.git` is a file pointing elsewhere: a linked worktree or a submodule.
    public let isLinked: Bool

    /// Creates a repository description.
    public init(root: VFSPath, isLinked: Bool = false) {
        self.root = root
        self.isLinked = isLinked
    }

    /// Finds the repository that contains `folder` by walking up until a `.git` entry is found,
    /// like Git does. A `.git` folder counts only if it has a `HEAD` (so a stray empty `.git`
    /// folder isn't a repository); a `.git` file is a worktree or submodule link.
    /// Does a few `stat` calls: call it off the main actor.
    public static func discover(from folder: VFSPath, probe: GitFileProbe = .local) -> GitRepository? {
        for candidate in folder.lineage.reversed() {
            let dotGit = candidate.isRoot ? "/.git" : candidate.string + "/.git"
            switch probe.kind(dotGit) {
            case .directory where probe.kind(dotGit + "/HEAD") == .file:
                return GitRepository(root: candidate)
            case .file:
                return GitRepository(root: candidate, isLinked: true)
            default:
                continue
            }
        }
        return nil
    }
}
