import Core
import Foundation
import Testing
@testable import Features

/// Repository discovery in temp folders, and finding `git` without the install prompt.
struct GitDiscoveryTests {
    /// A temp folder, removed when the test ends.
    final class TempDir {
        let url: URL

        init() throws {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("GitDiscoveryTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: url)
        }

        func path(_ relative: String = "") throws -> VFSPath {
            try VFSPath(url.appendingPathComponent(relative).path)
        }

        func makeFolder(_ relative: String) throws {
            try FileManager.default.createDirectory(
                at: url.appendingPathComponent(relative), withIntermediateDirectories: true
            )
        }

        func write(_ relative: String, _ text: String = "") throws {
            try Data(text.utf8).write(to: url.appendingPathComponent(relative))
        }
    }

    @Test func findsRepositoryFromNestedFolder() throws {
        let temp = try TempDir()
        try temp.makeFolder("repo/.git")
        try temp.write("repo/.git/HEAD", "ref: refs/heads/main\n")
        try temp.makeFolder("repo/src/deep")
        let repository = try GitRepository.discover(from: temp.path("repo/src/deep"))
        #expect(try repository == GitRepository(root: temp.path("repo")))
    }

    @Test func gitFileMarksWorktreeOrSubmodule() throws {
        let temp = try TempDir()
        try temp.makeFolder("repo/.git")
        try temp.write("repo/.git/HEAD", "ref: refs/heads/main\n")
        try temp.makeFolder("repo/vendor/lib/src")
        try temp.write("repo/vendor/lib/.git", "gitdir: ../../.git/modules/lib\n")
        let repository = try GitRepository.discover(from: temp.path("repo/vendor/lib/src"))
        #expect(try repository == GitRepository(root: temp.path("repo/vendor/lib"), isLinked: true))
    }

    @Test func emptyGitFolderIsNotARepository() throws {
        let temp = try TempDir()
        try temp.makeFolder("plain/.git")
        try temp.makeFolder("plain/sub")
        // Nothing above a temp folder is a repository either (unless /tmp is in one, which it isn't).
        #expect(try GitRepository.discover(from: temp.path("plain/sub")) == nil)
    }

    @Test func discoveryWithFakeProbe() throws {
        let probe = GitFileProbe { path in
            switch path {
            case "/.git": .directory // no HEAD: ignored
            case "/work/.git": .directory
            case "/work/.git/HEAD": .file
            default: nil
            }
        }
        #expect(try GitRepository.discover(from: VFSPath("/work/a/b"), probe: probe)?.root == VFSPath("/work"))
        #expect(try GitRepository.discover(from: VFSPath("/other"), probe: probe) == nil)
    }

    @Test func locatorPrefersCommandLineTools() async {
        let locator = GitToolLocator(
            isExecutable: { _ in true },
            developerDirectory: { "/Applications/Xcode.app/Contents/Developer" }
        )
        #expect(await locator.locate()?.path == GitToolLocator.commandLineToolsGit)
    }

    @Test func locatorUsesXcodeWhenOnlyXcodeIsInstalled() async {
        let xcodeGit = "/Applications/Xcode.app/Contents/Developer/usr/bin/git"
        let locator = GitToolLocator(
            isExecutable: { $0 == xcodeGit },
            developerDirectory: { "/Applications/Xcode.app/Contents/Developer" }
        )
        #expect(await locator.locate()?.path == xcodeGit)
    }

    @Test func locatorFindsNothingWithoutDeveloperTools() async {
        // `/usr/bin/git` exists (the shim) but must never be chosen.
        let locator = GitToolLocator(isExecutable: { $0 == "/usr/bin/git" }, developerDirectory: { nil })
        #expect(await locator.locate() == nil)
        // A selected developer folder that no longer has git (CLT removed) doesn't count either.
        let stale = GitToolLocator(
            isExecutable: { $0 == "/usr/bin/git" },
            developerDirectory: { "/Library/Developer/CommandLineTools" }
        )
        #expect(await stale.locate() == nil)
    }

    @Test func locatorFallsBackToHomebrew() async {
        let locator = GitToolLocator(isExecutable: { $0 == "/opt/homebrew/bin/git" }, developerDirectory: { nil })
        #expect(await locator.locate()?.path == "/opt/homebrew/bin/git")
    }

    @Test func serviceIsSilentlyOffWithoutGit() async throws {
        let temp = try TempDir()
        try temp.makeFolder("repo/.git")
        try temp.write("repo/.git/HEAD", "ref: refs/heads/main\n")
        let service = GitStatusService(locator: GitToolLocator(
            isExecutable: { _ in false },
            developerDirectory: { nil }
        ))
        #expect(try await service.status(of: temp.path("repo")) == nil)
    }

    @Test func readerArgumentsAndEnvironment() throws {
        let repository = try GitRepository(root: VFSPath("/my repo"))
        let arguments = GitStatusReader.arguments(for: repository)
        #expect(arguments.prefix(2) == ["-C", "/my repo"])
        #expect(arguments.contains("--porcelain=v2"))
        #expect(arguments.contains("-z"))
        #expect(arguments.contains("--no-optional-locks"))
        let environment = GitStatusReader.environment(from: ["GIT_DIR": "/x", "PATH": "/usr/bin"])
        #expect(environment["GIT_DIR"] == nil)
        #expect(environment["PATH"] == "/usr/bin")
        #expect(environment["GIT_OPTIONAL_LOCKS"] == "0")
    }
}
