import Foundation

/// Finds a real `git` binary without ever triggering the "install Command Line Tools" dialog.
///
/// `/usr/bin/git` is only a shim: without the Command Line Tools (or Xcode) installed, running it
/// shows a system install prompt. So the shim is never run. Instead the real binaries are looked
/// for, in order: the Command Line Tools, the developer folder `xcode-select -p` names (Xcode), then
/// Homebrew. `xcode-select -p` itself only prints a path and never prompts.
public struct GitToolLocator: Sendable {
    /// Where the Command Line Tools put `git`.
    public static let commandLineToolsGit = "/Library/Developer/CommandLineTools/usr/bin/git"
    /// Homebrew's `git` on Apple Silicon and on Intel.
    public static let homebrewGits = ["/opt/homebrew/bin/git", "/usr/local/bin/git"]

    /// Whether an executable file exists at a path.
    public var isExecutable: @Sendable (String) -> Bool
    /// The output of `xcode-select -p`, or `nil` if it fails (no developer tools selected).
    public var developerDirectory: @Sendable () async -> String?

    /// Creates a locator. The defaults look at the real system.
    public init(
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        developerDirectory: @escaping @Sendable () async -> String? = GitToolLocator.selectedDeveloperDirectory
    ) {
        self.isExecutable = isExecutable
        self.developerDirectory = developerDirectory
    }

    /// The `git` to run, or `nil` when none is installed.
    public func locate() async -> URL? {
        if isExecutable(Self.commandLineToolsGit) {
            return URL(fileURLWithPath: Self.commandLineToolsGit)
        }
        if let developer = await developerDirectory() {
            let git = developer + "/usr/bin/git"
            if isExecutable(git) {
                return URL(fileURLWithPath: git)
            }
        }
        return Self.homebrewGits.first(where: isExecutable).map { URL(fileURLWithPath: $0) }
    }

    /// Runs `/usr/bin/xcode-select -p`. It exits non-zero when no developer folder is selected.
    @Sendable
    public static func selectedDeveloperDirectory() async -> String? {
        guard let result = try? await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/xcode-select"), arguments: ["-p"], timeout: .seconds(5)
        ), result.status == 0
        else { return nil }
        let path = (String(bytes: result.output, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : nil
    }
}
