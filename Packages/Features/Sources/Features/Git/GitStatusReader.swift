import Foundation

/// Runs `git status` for one repository and parses the result.
public struct GitStatusReader: Sendable {
    /// The `git` binary (see ``GitToolLocator``).
    public let git: URL
    /// How long `git status` may take before it is stopped (huge repositories, slow disks).
    public let timeout: Duration

    /// Creates a reader.
    public init(git: URL, timeout: Duration = .seconds(10)) {
        self.git = git
        self.timeout = timeout
    }

    /// The arguments for `repository`.
    /// `--no-optional-locks`: a background status must not take `index.lock`, or it could make the
    /// user's own `git commit` in a terminal fail.
    public static func arguments(for repository: GitRepository) -> [String] {
        [
            "-C", repository.root.string, "--no-optional-locks",
            "status", "--porcelain=v2", "-z", "--branch", "--untracked-files=normal", "--ignored=no",
        ]
    }

    /// The environment for `git`: the app's own, minus variables that would point Git at another
    /// repository, and with prompts turned off (status never needs credentials).
    static func environment(from base: [String: String]) -> [String: String] {
        var environment = base
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_COMMON_DIR"] {
            environment[key] = nil
        }
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        return environment
    }

    /// Reads the status. Cancelling the task stops `git`.
    /// - Throws: ``GitError`` (timeout, non-zero exit, unreadable output) or `CancellationError`.
    public func read(_ repository: GitRepository) async throws -> GitStatusSnapshot {
        let result = try await ProcessRunner.run(
            git,
            arguments: Self.arguments(for: repository),
            environment: Self.environment(from: ProcessInfo.processInfo.environment),
            timeout: timeout
        )
        guard result.status == 0 else { throw GitError.failed(status: result.status) }
        let report = try GitPorcelainParser.parse(result.output)
        return GitStatusSnapshot(root: repository.root, report: report)
    }
}
