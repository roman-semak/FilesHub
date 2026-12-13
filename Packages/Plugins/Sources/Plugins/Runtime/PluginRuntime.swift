import Dispatch
import Foundation
import JavaScriptCore
import VFS

/// One plugin's JavaScript world: its own virtual machine and context, its `dualpane` API and a
/// per-call time limit. Provider plugins also make asynchronous file system calls through it
/// (``callProvider(_:_:_:)``, ADR 0019).
///
/// Why an actor with its own serial queue: a `JSContext` must never be used from two threads at
/// once, and the closures JavaScript calls back into run on whatever thread runs the script. An
/// actor serializes every use of the context. Its executor is a private serial dispatch queue
/// (rather than the shared Swift Concurrency thread pool) because a script call blocks its thread
/// until it returns or the time limit stops it; that wait must not take one of the few pool
/// threads the rest of the app runs on, and never the main thread.
public actor PluginRuntime {
    /// The plugin this runtime runs.
    public nonisolated let plugin: PluginBundle
    /// Runs every isolated method. `DispatchSerialQueue` can be an actor's executor (macOS 14+).
    private nonisolated let queue: DispatchSerialQueue
    let context: JSContext
    let recorder: PluginCallRecorder
    private let limit: ExecutionTimeLimit
    private var api: JSValue?
    /// Pending file system calls and requests (ADR 0019).
    let bridge: PluginAsyncBridge
    let fetcher: PluginFetcher
    /// File system id → what its implementation supports; filled in by ``load()``.
    private(set) var providerCapabilities: [String: ProviderCapabilities] = [:]
    /// Set by ``shutDown()``: every call fails from then on.
    private(set) var isShutDown = false

    /// Tells Swift to run this actor's code on ``queue``.
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// Creates a runtime. Call ``load()`` before running commands.
    /// - Parameters:
    ///   - timeLimit: the longest one entry into JavaScript (loading `main.js`, one command, one
    ///     step of a file system call) may use the CPU.
    ///   - services: network, Keychain and limits for provider plugins (none by default).
    public init(
        plugin: PluginBundle, timeLimit: Duration = .seconds(2), services: PluginServices = PluginServices()
    ) throws(PluginError) {
        // JavaScriptCore returns `nil` here only when it can't allocate a virtual machine.
        guard let machine = JSVirtualMachine(), let context = JSContext(virtualMachine: machine) else {
            throw .javaScript(message: "JavaScriptCore is unavailable", line: nil)
        }
        context.name = plugin.id
        self.plugin = plugin
        self.context = context
        queue = DispatchSerialQueue(label: "app.dualpane.plugin.\(plugin.id)")
        recorder = PluginCallRecorder(manifest: plugin.manifest)
        bridge = PluginAsyncBridge(limits: services.limits)
        fetcher = services.fetcher(for: plugin.manifest)
        let components = timeLimit.components
        limit = ExecutionTimeLimit(seconds: Double(components.seconds) + Double(components.attoseconds) / 1e18)
    }

    /// Installs the API and runs `main.js`, which registers the command handlers.
    /// - Throws: ``PluginError`` for a script error, a timeout, a handler for an undeclared command,
    ///   or when scripts can't be time-limited on this system.
    public func load() throws(PluginError) {
        try limit.install(on: context)
        api = PluginAPI.install(in: context, recorder: recorder)
        try installProviderSupport()
        let script = plugin.script
        let source = plugin.folder.appending(path: "main.js")
        try evaluate { $0.evaluateScript(script, withSourceURL: source) }
        if let undeclared = recorder.undeclared.first {
            throw .undeclaredCommand(undeclared)
        }
        if let undeclared = recorder.undeclaredProviders.first {
            throw .undeclaredProvider(undeclared)
        }
        providerCapabilities = try checkProviders()
    }

    /// Makes the helpers `main.js` can't replace, adds the provider API and connects requests to
    /// their Swift tasks.
    private func installProviderSupport() throws(PluginError) {
        var helpers: JSValue?
        try evaluate { context in
            helpers = context.evaluateScript(PluginAsyncBridge.helperSource)
            return helpers
        }
        let decode: @convention(block) (JSValue) -> JSValue? = { PluginAPI.decodeUTF8($0) }
        bridge.invoke = helpers?.forProperty("invoke")
        bridge.makeError = helpers?.forProperty("makeError")
        bridge.makeResponse = helpers?.forProperty("makeResponse")?
            .call(withArguments: [unsafeBitCast(decode, to: AnyObject.self)])
        if let api {
            PluginAPI.installProviderAPI(on: api, recorder: recorder, bridge: bridge)
        }
        let fetcher = fetcher
        // Runs on this actor's queue (from `dualpane.fetch`); the task does the network work off it
        // and comes back through the actor to resolve the script's promise.
        bridge.spawn = { [weak self] id, request in
            // Capture `self` again: older compilers reject a task sharing the closure's weak variable.
            Task { [weak self] in
                let result: Result<PluginFetchResponse, PluginNetworkError>
                do throws(PluginNetworkError) {
                    result = try await .success(fetcher.fetch(request))
                } catch {
                    result = .failure(error)
                }
                await self?.deliver(id, result)
            }
        }
    }

    /// Runs the handler of `commandID` with `snapshot` as `dualpane.context` and its argument.
    /// - Returns: the operations and messages the command asked for. Nothing is returned (and so
    ///   nothing is submitted) when the call fails.
    public func run(_ commandID: String, context snapshot: PluginContext) throws(PluginError) -> PluginCallResult {
        guard let handler = recorder.handlers[commandID] else { throw .noHandler(commandID) }
        let contextValue = makeContextValue(snapshot)
        api?.setValue(contextValue, forProperty: "context")
        recorder.begin()
        defer { recorder.end() }
        do throws(PluginError) {
            try evaluate { _ in handler.call(withArguments: [contextValue as Any]) }
        } catch let .timedOut(seconds) {
            throw .timedOut(seconds: seconds)
        } catch {
            // An API misuse is reported as itself, not as the JavaScript exception it raised.
            throw recorder.failure ?? error
        }
        if let failure = recorder.failure {
            throw failure
        }
        return recorder.result
    }

    /// Marks the runtime stopped (see ``shutDown()``).
    func markShutDown() {
        isShutDown = true
    }

    /// Runs `body` under the time limit and turns a pending exception into a ``PluginError``.
    func evaluate(_ body: (JSContext) -> JSValue?) throws(PluginError) {
        context.exception = nil
        limit.reset()
        _ = body(context)
        let exception = context.exception
        context.exception = nil
        if limit.didFire {
            // When the watchdog stops a promise callback, JavaScriptCore keeps the termination
            // pending and the *next* entry would be killed by it. One throwaway entry absorbs it.
            limit.reset()
            context.evaluateScript("0")
            context.exception = nil
            throw .timedOut(seconds: limit.seconds)
        }
        if let exception {
            let line = exception.forProperty("line").flatMap { $0.isNumber ? Int($0.toInt32()) : nil }
            throw .javaScript(message: exception.toString() ?? "", line: line)
        }
    }

    /// A deeply frozen `{ activePane: { path }, otherPane: { path }, selection: [...] }`.
    private func makeContextValue(_ snapshot: PluginContext) -> JSValue? {
        let object: [String: Any] = [
            "activePane": ["path": snapshot.activePath],
            "otherPane": ["path": snapshot.otherPath],
            "selection": snapshot.selection,
        ]
        guard let value = JSValue(object: object, in: context) else { return nil }
        let freeze = context.objectForKeyedSubscript("Object")?.forProperty("freeze")
        for key in ["activePane", "otherPane", "selection"] {
            freeze?.call(withArguments: [value.forProperty(key) as Any])
        }
        freeze?.call(withArguments: [value])
        return value
    }
}
