import Foundation
import Testing
@testable import Plugins

struct RuntimeTests {
    @Test func exposesOnlyTheDualPaneAPI() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function () {
          var names = ["registerCommand", "showMessage", "copy", "move", "trash", "mkdir", "rename"];
          var report = names.map(function (n) { return n + ":" + typeof dualpane[n]; });
          var globals = ["require", "fetch", "XMLHttpRequest", "setTimeout", "process", "WebSocket", "importScripts"];
          report = report.concat(globals.map(function (n) { return n + ":" + typeof globalThis[n]; }));
          report.push("delete:" + typeof dualpane.delete);
          report.push("api:" + dualpane.apiVersion);
          dualpane.showMessage(report.join(","));
        });
        """)
        let result = try await runtime.run("run", context: TestPlugins.context)
        let report = try #require(result.messages.first)
        for name in ["registerCommand", "showMessage", "copy", "move", "trash", "mkdir", "rename"] {
            #expect(report.contains("\(name):function"))
        }
        for name in ["require", "fetch", "XMLHttpRequest", "setTimeout", "process", "WebSocket", "importScripts"] {
            #expect(report.contains("\(name):undefined"), "\(name) must not exist")
        }
        #expect(report.contains("delete:undefined"))
        #expect(report.contains("api:1"))
    }

    @Test func handlersSeeAFrozenContext() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function (ctx) {
          try { ctx.selection.push("/evil"); } catch (e) {}
          ctx.activePane.path = "/elsewhere";
          dualpane.showMessage([ctx.activePane.path, ctx.otherPane.path, ctx.selection.join("|"),
                                dualpane.context === ctx].join(";"));
        });
        """)
        // Frozen: `push` throws, and assigning a property is silently ignored outside strict mode.
        let result = try await runtime.run("run", context: TestPlugins.context)
        #expect(result.messages == ["/left;/right;/left/a.txt|/left/b.txt;true"])
        #expect(result.actions.isEmpty)
    }

    @Test func operationsAreRecordedAsDescriptions() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function (ctx) {
          var described = dualpane.copy(ctx.selection);
          dualpane.move("a.txt", "/right/sub");
          dualpane.mkdir("New");
          dualpane.rename("/left/b.txt", "c.txt");
          dualpane.trash(["x", "y"]);
          dualpane.showMessage(described.type + " " + described.items.length);
        });
        """)
        let result = try await runtime.run("run", context: TestPlugins.context)
        #expect(result.actions == [
            .copy(items: ["/left/a.txt", "/left/b.txt"], folder: nil),
            .move(items: ["a.txt"], folder: "/right/sub"),
            .makeDirectory(path: "New"),
            .rename(path: "/left/b.txt", newName: "c.txt"),
            .trash(items: ["x", "y"]),
        ])
        #expect(result.messages == ["copy 2"])
    }

    @Test func eachCallStartsEmpty() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function () { dualpane.mkdir("A"); });
        """)
        _ = try await runtime.run("run", context: TestPlugins.context)
        let second = try await runtime.run("run", context: TestPlugins.context)
        #expect(second.actions == [.makeDirectory(path: "A")])
    }

    @Test func operationsNeedThePermission() async throws {
        let runtime = try await TestPlugins.runtime(permissions: [], script: """
        dualpane.registerCommand("run", function () {
          try { dualpane.trash("/left/a.txt"); } catch (e) { dualpane.showMessage("caught"); }
        });
        """)
        // Even when the script swallows the exception, the call fails and nothing is submitted.
        await #expect(throws: PluginError.permissionDenied(.operations)) {
            try await runtime.run("run", context: TestPlugins.context)
        }
    }

    @Test func operationsOutsideACommandAreRefused() async throws {
        let plugin = try TestPlugins.bundle(script: "dualpane.mkdir('/x');")
        let runtime = try PluginRuntime(plugin: plugin, timeLimit: .milliseconds(300))
        await #expect {
            try await runtime.load()
        } throws: { error in
            guard case let .javaScript(message, _) = error as? PluginError else { return false }
            return message.contains("mkdir")
        }
    }

    @Test func badArgumentsAreTypedErrors() async throws {
        let runtime = try await TestPlugins.runtime(script: """
        dualpane.registerCommand("run", function () { dualpane.copy([1, 2]); });
        """)
        await #expect {
            try await runtime.run("run", context: TestPlugins.context)
        } throws: { error in
            guard case let .invalidArgument(function, _) = error as? PluginError else { return false }
            return function == "copy"
        }
    }
}
