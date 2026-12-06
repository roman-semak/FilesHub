import Foundation

/// The Git state of one file or folder, as shown in a pane's Git column.
public enum GitFileStatus: String, Sendable, CaseIterable {
    /// Changed in the index or the working tree (also: type changed; folders that contain changes).
    case modified
    /// New in the index (also: a copy).
    case added
    /// Removed from the index or the working tree.
    case deleted
    /// Renamed in the index.
    case renamed
    /// Not tracked by Git.
    case untracked
    /// A merge conflict that isn't resolved yet.
    case conflicted
    /// Ignored by `.gitignore` (only when ignored files are asked for).
    case ignored

    /// The short letter shown in the column, following `git status --short` where it has one.
    public var letter: String {
        switch self {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "?"
        case .conflicted: "U"
        case .ignored: "!"
        }
    }

    /// A name for tooltips and VoiceOver.
    public var title: String {
        switch self {
        case .modified: String(localized: "Modified", bundle: .module)
        case .added: String(localized: "Added", bundle: .module)
        case .deleted: String(localized: "Deleted", bundle: .module)
        case .renamed: String(localized: "Renamed", bundle: .module)
        case .untracked: String(localized: "Untracked", bundle: .module)
        case .conflicted: String(localized: "Conflicted", bundle: .module)
        case .ignored: String(localized: "Ignored", bundle: .module)
        }
    }

    /// Which status wins when two apply to the same path (e.g. deleted in the index and untracked
    /// on disk): the one that needs the user's attention most.
    var rank: Int {
        switch self {
        case .ignored: 0
        case .untracked: 1
        case .modified: 2
        case .added: 3
        case .renamed: 4
        case .deleted: 5
        case .conflicted: 6
        }
    }

    /// What a folder above a path with this status shows: conflicts stay visible, everything else
    /// is "modified". Ignored files don't make a folder modified.
    var rolledUp: GitFileStatus? {
        switch self {
        case .ignored: nil
        case .conflicted: .conflicted
        default: .modified
        }
    }

    /// The more important of two statuses.
    func merged(with other: GitFileStatus?) -> GitFileStatus {
        guard let other else { return self }
        return other.rank > rank ? other : self
    }
}
