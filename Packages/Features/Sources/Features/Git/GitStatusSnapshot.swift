import Core
import Foundation

/// The Git status of one repository, ready for per-row lookups in a pane.
///
/// Folders are rolled up when the snapshot is built: a folder with any change below it is
/// "modified" (or "conflicted" if a conflict is below it). Lookups are dictionary hits, so a
/// table can ask for every visible row cheaply.
public struct GitStatusSnapshot: Sendable, Equatable {
    /// The working tree root.
    public let root: VFSPath
    /// Branch, upstream, ahead/behind.
    public let branch: GitBranchStatus
    /// Every changed path Git reported.
    public let entries: [GitStatusEntry]
    /// Status by path relative to `root`, folders included. Keys are `String`s on purpose:
    /// Swift compares them by canonical equivalence, so Git's precomposed (NFC) names match names
    /// on disk stored decomposed (NFD).
    private let byPath: [String: GitFileStatus]
    /// Untracked folders (relative), whose contents Git doesn't list one by one.
    private let untrackedFolders: Set<String>

    /// Builds the lookup tables. Runs off the main actor (it's part of reading the status).
    public init(root: VFSPath, report: GitStatusReport) {
        self.root = root
        branch = report.branch
        entries = report.entries
        var byPath: [String: GitFileStatus] = [:]
        var untracked = Set<String>()
        for entry in report.entries {
            byPath[entry.path] = entry.status.merged(with: byPath[entry.path])
            if entry.isDirectory, entry.status == .untracked {
                untracked.insert(entry.path)
            }
            guard let rolled = entry.status.rolledUp else { continue }
            var components = entry.path.split(separator: "/", omittingEmptySubsequences: true)
            while !components.isEmpty {
                components.removeLast()
                let folder = components.joined(separator: "/")
                byPath[folder] = rolled.merged(with: byPath[folder])
            }
        }
        self.byPath = byPath
        untrackedFolders = untracked
    }

    /// The status of `path`, or `nil` when it is unchanged or outside the repository.
    public func status(of path: VFSPath) -> GitFileStatus? {
        guard path.hasPrefix(root) else { return nil }
        let components = path.components.dropFirst(root.components.count)
        // `.git` itself and anything inside it is never "changed".
        if components.first == ".git" {
            return nil
        }
        if let status = byPath[components.joined(separator: "/")] {
            return status
        }
        guard !untrackedFolders.isEmpty else { return nil }
        var prefix = Array(components.dropLast())
        while !prefix.isEmpty {
            if untrackedFolders.contains(prefix.joined(separator: "/")) {
                return .untracked
            }
            prefix.removeLast()
        }
        return nil
    }

    public static func == (lhs: GitStatusSnapshot, rhs: GitStatusSnapshot) -> Bool {
        lhs.root == rhs.root && lhs.branch == rhs.branch && lhs.entries == rhs.entries
    }
}
