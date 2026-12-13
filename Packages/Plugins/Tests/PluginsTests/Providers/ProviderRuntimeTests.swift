import Core
import Foundation
import Testing
import VFS
@testable import Plugins

/// Asynchronous file system calls into a script: fetch, time limits, cancellation, shutdown.
struct ProviderRuntimeTests {
    /// A provider whose `stat` reports what `body` computes (as the entry's `name`).
    private static func statScript(_ body: String) -> String {
        """
        dualpane.registerProvider("fs", {
          list: function () { return []; },
          read: function () { return new Uint8Array(0); },
          stat: async function (path) { \(body) }
        });
        """
    }

    private static func echoTransport() -> ScriptedTransport {
        ScriptedTransport { request in
            PluginHTTPResponse(
                status: 201, headers: ["X-Echo": request.headers["Authorization"] ?? "none"],
                body: Data(#"{"hello": "wörld"}"#.utf8)
            )
        }
    }

    @Test func fetchResolvesWithAResponseObject() async throws {
        let transport = Self.echoTransport()
        let (provider, _) = try await ProviderFixture.inline(Self.statScript("""
        var r = await dualpane.fetch("https://api.test/x", { headers: { Accept: "application/json" } });
        var bytes = r.bytes instanceof Uint8Array;
        return { kind: "directory", name: [r.status, r.ok, r.url, r.headers["x-echo"], r.json().hello, r.text().length,
                                           bytes, Object.isFrozen(r)].join("|") };
        """), transport: transport)
        // The raw call result, before `stat` would drop the `name` carrying the report.
        let value = try await provider.runtime.callProvider("fs", "stat", [.string("/")])
        #expect(value["name"]?.string == "201|true|https://api.test/x|none|wörld|18|true|true")
        #expect(transport.requests.first?.headers["Accept"] == "application/json")
    }

    @Test func fetchIsOnlyThereWithTheNetworkPermission() async throws {
        let (provider, _) = try await ProviderFixture.inline(
            Self.statScript(#"return { kind: "directory", name: typeof dualpane.fetch };"#), hosts: []
        )
        let value = try await provider.runtime.callProvider("fs", "stat", [.string("/")])
        #expect(value["name"]?.string == "undefined")
    }

    @Test func fetchOutsideAFileSystemCallIsRefused() async throws {
        let (provider, _) = try await ProviderFixture.inline("""
        var atLoad = "pending";
        dualpane.fetch("https://api.test/x").then(function () { atLoad = "sent"; }, function (e) { atLoad = e.code; });
        \(Self.statScript(#"return { kind: "directory", name: atLoad };"#))
        """, transport: Self.echoTransport())
        let value = try await provider.runtime.callProvider("fs", "stat", [.string("/")])
        #expect(value["name"]?.string == "unavailable")
    }

    @Test func aPromiseThatNeverSettlesTimesOut() async throws {
        var limits = ProviderFixture.limits
        limits.callTimeout = .milliseconds(200)
        let (provider, _) = try await ProviderFixture.inline(
            Self.statScript("return new Promise(function () {});"), limits: limits
        )
        let started = ContinuousClock.now
        await #expect(throws: VFSError.self) { try await provider.stat(.root) }
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func aRunawayPromiseCallbackIsStoppedAndTheRuntimeRecovers() async throws {
        let transport = Self.echoTransport()
        let (provider, _) = try await ProviderFixture.inline(Self.statScript("""
        if (path === "/loop") { await dualpane.fetch("https://api.test/x"); while (true) {} }
        return { kind: "directory" };
        """), transport: transport, timeLimit: .milliseconds(200))
        await #expect {
            try await provider.runtime.callProvider("fs", "stat", [.string("/loop")])
        } throws: { error in
            guard case .timedOut = error as? PluginError else { return false }
            return true
        }
        // The watchdog's termination must not leak into the next call.
        #expect(try await provider.stat(.root).kind == .directory)
    }

    @Test func cancellingACallCancelsItsRequests() async throws {
        let started = AsyncStream<Void>.makeStream()
        let transport = ScriptedTransport { _ in
            started.continuation.yield()
            try await Task.sleep(for: .seconds(30))
            return PluginHTTPResponse(status: 200)
        }
        let (provider, _) = try await ProviderFixture.inline(
            Self.statScript(#"await dualpane.fetch("https://api.test/slow"); return { kind: "directory" };"#),
            transport: transport
        )
        let call = Task { try await provider.stat(.root) }
        var iterator = started.stream.makeAsyncIterator()
        await iterator.next()
        let cancelled = ContinuousClock.now
        call.cancel()
        await #expect(throws: VFSError.self) { try await call.value }
        #expect(ContinuousClock.now - cancelled < .seconds(5))
    }

    @Test func shuttingDownFailsPendingCalls() async throws {
        let (provider, runtime) = try await ProviderFixture
            .inline(Self.statScript("return new Promise(function () {});"))
        let call = Task { try await provider.stat(.root) }
        try await Task.sleep(for: .milliseconds(100))
        await runtime.shutDown()
        await #expect(throws: VFSError.self) { try await call.value }
        await #expect(throws: VFSError.self) { try await provider.stat(.root) }
    }

    @Test func scriptErrorCodesBecomeVFSErrors() async throws {
        let (provider, _) = try await ProviderFixture.inline(Self.statScript("""
        if (path === "/gone") { throw dualpane.error("notFound", "no"); }
        if (path === "/null") { return null; }
        if (path === "/odd") { throw new Error("boom"); }
        return { kind: "directory" };
        """))
        await #expect { try await provider.stat(VFSPath("/gone")) } throws: { error in
            guard case .notFound = error as? VFSError else { return false }
            return true
        }
        await #expect { try await provider.stat(VFSPath("/null")) } throws: { error in
            guard case .notFound = error as? VFSError else { return false }
            return true
        }
        await #expect { try await provider.stat(VFSPath("/odd")) } throws: { error in
            guard case let .underlying(_, inner) = error as? VFSError else { return false }
            return (inner as? PluginCallFailure)?.message == "Error: boom" || (inner as? PluginCallFailure)?
                .message == "boom"
        }
    }

    @Test func incompleteProvidersFailToLoad() async throws {
        await #expect(throws: PluginError.incompleteProvider(id: "fs", missing: "read")) {
            try await ProviderFixture
                .inline(#"dualpane.registerProvider("fs", { list: function () {}, stat: function () {} });"#)
        }
        await #expect(throws: PluginError.incompleteProvider(id: "fs", missing: "commitWrite")) {
            try await ProviderFixture.inline("""
            dualpane.registerProvider("fs", { list: function () {}, stat: function () {}, read: function () {},
              openWrite: function () {}, writeChunk: function () {}, abortWrite: function () {} });
            """)
        }
        await #expect(throws: PluginError.noProvider("fs")) { try await ProviderFixture.inline("") }
        await #expect(throws: PluginError.undeclaredProvider("other")) {
            try await ProviderFixture.inline(#"dualpane.registerProvider("other", {});"#)
        }
    }
}
