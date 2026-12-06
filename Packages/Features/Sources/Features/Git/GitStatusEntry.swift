import Foundation

/// One changed path from `git status`.
public struct GitStatusEntry: Sendable, Equatable {
    /// Path relative to the repository root, `/`-separated, without a trailing slash.
    public var path: String
    /// What changed.
    public var status: GitFileStatus
    /// The path before a rename or copy.
    public var originalPath: String?
    /// `true` for an untracked folder: everything below it is untracked too.
    public var isDirectory: Bool

    /// Creates an entry.
    public init(path: String, status: GitFileStatus, originalPath: String? = nil, isDirectory: Bool = false) {
        self.path = path
        self.status = status
        self.originalPath = originalPath
        self.isDirectory = isDirectory
    }
}

/// Everything `git status --porcelain=v2 --branch` reported.
public struct GitStatusReport: Sendable, Equatable {
    /// The branch headers.
    public var branch = GitBranchStatus()
    /// Changed paths, in Git's order.
    public var entries: [GitStatusEntry] = []

    /// Creates a report.
    public init(branch: GitBranchStatus = GitBranchStatus(), entries: [GitStatusEntry] = []) {
        self.branch = branch
        self.entries = entries
    }
}
