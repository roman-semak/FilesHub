import Foundation

/// The branch line of `git status --branch`: current branch, upstream, and how far apart they are.
public struct GitBranchStatus: Sendable, Equatable {
    /// The branch name, or `nil` on a detached HEAD.
    public var head: String?
    /// The current commit, or `nil` before the first commit.
    public var commit: String?
    /// The upstream branch (e.g. `origin/main`), if one is set.
    public var upstream: String?
    /// Commits on this branch that the upstream doesn't have.
    public var ahead = 0
    /// Commits on the upstream that this branch doesn't have.
    public var behind = 0

    /// Creates a branch status.
    public init(head: String? = nil, commit: String? = nil, upstream: String? = nil, ahead: Int = 0, behind: Int = 0) {
        self.head = head
        self.commit = commit
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
    }

    /// The branch name, or the short commit id on a detached HEAD.
    public var displayName: String {
        if let head {
            return head
        }
        if let commit {
            return String(localized: "detached at \(String(commit.prefix(7)))", bundle: .module)
        }
        return String(localized: "detached", bundle: .module)
    }
}
