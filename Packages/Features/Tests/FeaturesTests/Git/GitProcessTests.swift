import Core
import Foundation
import Testing
@testable import Features

/// Running real processes: cancellation, timeout, and `git status` in a temp repository.
struct GitProcessTests {
    private static let sleep = URL(fileURLWithPath: "/bin/sleep")

    @Test func returnsOutputAndStatus() async throws {
        let result = try await ProcessRunner.run(
            URL(fileURLWithPath: "/bin/echo"), arguments: ["hello"], timeout: .seconds(10)
        )
        #expect(result.status == 0)
        #expect(String(bytes: result.output, encoding: .utf8) == "hello\n")
    }

    @Test func largeOutputDoesNotDeadlock() async throws {
        // More than a pipe buffer (64 KB): the runner must drain while the child writes.
        let result = try await ProcessRunner.run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 1000000 /dev/zero"],
            timeout: .seconds(20)
        )
        #expect(result.output.count == 1_000_000)
    }

    @Test func timeoutTerminatesTheProcess() async {
        let started = ContinuousClock.now
        await #expect(throws: GitError.timedOut) {
            try await ProcessRunner.run(Self.sleep, arguments: ["30"], timeout: .milliseconds(200))
        }
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func cancellationTerminatesTheProcess() async {
        let started = ContinuousClock.now
        let task = Task {
            try await ProcessRunner.run(Self.sleep, arguments: ["30"], timeout: .seconds(60))
        }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func missingExecutableIsALaunchFailure() async {
        await #expect(throws: GitError.self) {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/nonexistent/tool"), arguments: [], timeout: .seconds(5)
            )
        }
    }

    /// Only when real git is installed (never through the `/usr/bin/git` shim).
    @Test func realGitStatusInTempRepository() async throws {
        guard let git = await GitToolLocator().locate() else { return }
        let temp = try GitDiscoveryTests.TempDir()
        let root = temp.url.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func run(_ arguments: [String]) async throws {
            let result = try await ProcessRunner.run(
                git, arguments: ["-C", root.path] + arguments,
                environment: GitStatusReader.environment(from: ProcessInfo.processInfo.environment),
                timeout: .seconds(20)
            )
            #expect(result.status == 0, "git \(arguments)")
        }
        try await run(["init", "-q", "-b", "main"])
        try Data("one".utf8).write(to: root.appendingPathComponent("tracked.txt"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("sub dir"),
            withIntermediateDirectories: true
        )
        try Data("x".utf8).write(to: root.appendingPathComponent("sub dir/файл.txt"))
        try await run(["add", "."])
        try await run(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-q", "-m", "init"])
        try Data("two".utf8).write(to: root.appendingPathComponent("tracked.txt"))
        try Data("new".utf8).write(to: root.appendingPathComponent("new file.txt"))
        try await run(["mv", "sub dir/файл.txt", "sub dir/перейменований.txt"])

        let rootPath = try VFSPath(root.path)
        let service = GitStatusService()
        let snapshot = try #require(await service.status(of: rootPath.appending("sub dir")))
        #expect(snapshot.root == rootPath)
        #expect(snapshot.branch.head == "main")
        #expect(try snapshot.status(of: rootPath.appending("tracked.txt")) == .modified)
        #expect(try snapshot.status(of: rootPath.appending("new file.txt")) == .untracked)
        #expect(try snapshot.status(of: rootPath.appending("sub dir").appending("перейменований.txt")) == .renamed)
        #expect(try snapshot.status(of: rootPath.appending("sub dir")) == .modified)
    }
}
