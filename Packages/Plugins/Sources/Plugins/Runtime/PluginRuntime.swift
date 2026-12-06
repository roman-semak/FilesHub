import Dispatch
import Foundation
import JavaScriptCore

/// One plugin's JavaScript world: its own virtual machine and context, its `dualpane` API and a
/// per-call time limit.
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
    private let context: JSContext
    private let recorder: PluginCallRecorder
    private let limit: ExecutionTimeLimit
    private var api: JSValue?

    /// Tells Swift to run this actor's code on ``queue``.
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// Creates a runtime. Call ``load()`` before running commands.
    /// - Parameter timeLimit: the longest one call (loading `main.js`, or one command) may run.
    public init(plugin: PluginBundle, timeLimit: Duration = .seconds(2)) throws(PluginError) {
        // JavaScriptCore returns `nil` here only when it can't allocate a virtual machine.
        guard let machine = JSVirtualMachine(), let context = JSContext(virtualMachine: machine) else {
            throw .javaScript(message: "JavaScriptCore is unavailable", line: nil)
        }
        context.name = plugin.id
        self.plugin = plugin
        self.context = context
        queue = DispatchSerialQueue(label: "app.dualpane.plugin.\(plugin.id)")
        recorder = PluginCallRecorder(manifest: plugin.manifest)
        let components = timeLimit.components
        limit = ExecutionTimeLimit(seconds: Double(components.seconds) + Double(components.attoseconds) / 1e18)
    }

    /// Installs the API and runs `main.js`, which registers the command handlers.
    /// - Throws: ``PluginError`` for a script error, a timeout, a handler for an undeclared command,
    ///   or when scripts can't be time-limited on this system.
    public func load() throws(PluginError) {
        try limit.install(on: context)
        api = PluginAPI.install(in: context, recorder: recorder)
        let script = plugin.script
        let source = plugin.folder.appending(path: "main.js")
        try evaluate { $0.evaluateScript(script, withSourceURL: source) }
        if let undeclared = recorder.undeclared.first {
            throw .undeclaredCommand(undeclared)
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

    /// Runs `body` under the time limit and turns a pending exception into a ``PluginError``.
    private func evaluate(_ body: (JSContext) -> JSValue?) throws(PluginError) {
        context.exception = nil
        limit.reset()
        _ = body(context)
        let exception = context.exception
        context.exception = nil
        if limit.didFire {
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
