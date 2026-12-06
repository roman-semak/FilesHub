import Core
import Foundation
import os

/// Gives a pane the Git status of the folder it shows. The UI only knows this protocol.
public protocol GitStatusProviding: Sendable {
    /// The status of the repository that contains `folder`, or `nil` when there is none (or Git
    /// isn't available). Cancelling the calling task stops the work.
    func status(of folder: VFSPath) async -> GitStatusSnapshot?
}

/// Git status for local folders: finds the repository, the `git` binary, and runs `git status`.
///
/// Everything that can go wrong just returns `nil`: the Git column is a hint, never an error dialog.
/// A missing `git` is logged once. A repository whose status timed out (e.g. a home folder that is
/// a dotfiles repository) is not asked again in this session.
public actor GitStatusService: GitStatusProviding {
    private let locator: GitToolLocator
    private let probe: GitFileProbe
    private let timeout: Duration
    /// Started once; concurrent callers await the same lookup.
    private var gitLookup: Task<URL?, Never>?
    private var loggedMissingGit = false
    private var slowRoots: Set<VFSPath> = []

    /// Creates a service. Paths are POSIX paths on the local disk: give it only to local panes.
    public init(
        locator: GitToolLocator = GitToolLocator(),
        probe: GitFileProbe = .local,
        timeout: Duration = .seconds(10)
    ) {
        self.locator = locator
        self.probe = probe
        self.timeout = timeout
    }

    public func status(of folder: VFSPath) async -> GitStatusSnapshot? {
        guard let repository = GitRepository.discover(from: folder, probe: probe),
              !slowRoots.contains(repository.root),
              let git = await gitBinary()
        else { return nil }
        do {
            return try await GitStatusReader(git: git, timeout: timeout).read(repository)
        } catch GitError.timedOut {
            slowRoots.insert(repository.root)
            Logger.git.notice("git status timed out; Git column disabled for this repository")
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            Logger.git.debug("git status failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func gitBinary() async -> URL? {
        let lookup = gitLookup ?? Task { [locator] in await locator.locate() }
        gitLookup = lookup
        let git = await lookup.value
        if git == nil, !loggedMissingGit {
            loggedMissingGit = true
            Logger.git.info("No git found (Command Line Tools not installed); Git status is off")
        }
        return git
    }
}

extension Logger {
    static let git = Logger(subsystem: "app.dualpane", category: "git")
}
