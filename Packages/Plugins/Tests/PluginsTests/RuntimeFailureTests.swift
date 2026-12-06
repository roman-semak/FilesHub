import Foundation
import Testing
@testable import Plugins

/// Errors from JavaScript and the time limit.
struct RuntimeFailureTests {
    @Test func anInfiniteLoopInACommandIsStopped() async throws {
        let runtime = try await TestPlugins.runtime(commands: ["spin", "ok"], script: """
        dualpane.registerCommand("spin", function () { dualpane.mkdir("partial"); while (true) {} });
        dualpane.registerCommand("ok", function () { dualpane.showMessage("still alive"); });
        """)
        let start = ContinuousClock.now
        await #expect(throws: PluginError.timedOut(seconds: 0.3)) {
            try await runtime.run("spin", context: TestPlugins.context)
        }
        #expect(ContinuousClock.now - start < .seconds(5))
        // The runtime still works afterwards.
        let result = try await runtime.run("ok", context: TestPlugins.context)
        #expect(result.messages == ["still alive"])
        #expect(result.actions.isEmpty)
    }

    @Test func catchingTheTimeoutDoesNotHelp() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function () {
          try { while (true) {} } catch (e) { dualpane.showMessage("caught"); }
        });
        """)
        await #expect(throws: PluginError.timedOut(seconds: 0.3)) {
            try await runtime.run("run", context: TestPlugins.context)
        }
    }

    @Test func anInfiniteLoopWhileLoadingIsStopped() async throws {
        let plugin = try TestPlugins.bundle(script: "for (;;) {}")
        let runtime = try PluginRuntime(plugin: plugin, timeLimit: .milliseconds(200))
        await #expect(throws: PluginError.timedOut(seconds: 0.2)) {
            try await runtime.load()
        }
    }

    @Test func thrownErrorsBecomeTypedErrorsWithTheLine() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function () {
          throw new Error("boom");
        });
        """)
        await #expect(throws: PluginError.javaScript(message: "Error: boom", line: 2)) {
            try await runtime.run("run", context: TestPlugins.context)
        }
    }

    @Test func syntaxErrorsFailTheLoad() async throws {
        let runtime = try PluginRuntime(plugin: TestPlugins.bundle(script: "function ( {"))
        await #expect {
            try await runtime.load()
        } throws: { error in
            guard case let .javaScript(message, line) = error as? PluginError else { return false }
            return message.contains("SyntaxError") && line == 1
        }
    }

    @Test func missingAndUndeclaredHandlers() async throws {
        let runtime = try await TestPlugins.runtime(commands: ["run", "other"], script: """
        dualpane.registerCommand("run", function () {});
        """)
        await #expect(throws: PluginError.noHandler("other")) {
            try await runtime.run("other", context: TestPlugins.context)
        }

        let undeclared = try PluginRuntime(plugin: TestPlugins.bundle(script: """
        dualpane.registerCommand("run", function () {});
        dualpane.registerCommand("sneaky", function () {});
        """))
        await #expect(throws: PluginError.undeclaredCommand("sneaky")) {
            try await undeclared.load()
        }
    }

    @Test func errorsHaveMessages() {
        let errors: [PluginError] = [
            .javaScript(message: "x", line: 1), .javaScript(message: "x", line: nil), .timedOut(seconds: 2),
            .timeLimitUnavailable, .notEnabled("a"), .noHandler("a"), .undeclaredCommand("a"),
            .permissionDenied(.operations), .invalidArgument(function: "copy", reason: "r"), .invalidRequest("r"),
        ]
        for error in errors {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }
}
