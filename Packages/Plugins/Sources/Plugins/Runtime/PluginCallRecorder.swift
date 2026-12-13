import JavaScriptCore

/// The Swift side of the `dualpane` object: the registered handlers and what the running command
/// asked for. Only touched on the plugin's runtime executor (it is owned by ``PluginRuntime`` and
/// the API functions JavaScript calls run on that same thread), so it needs no locking.
final class PluginCallRecorder {
    /// Most operations one call may ask for.
    static let maxActions = 1000
    /// Most messages one call may show.
    static let maxMessages = 5
    /// Longest message kept, in characters.
    static let maxMessageLength = 2000

    let manifest: PluginManifest
    /// Command id → JavaScript function.
    private(set) var handlers: [String: JSValue] = [:]
    /// Handlers for commands the manifest doesn't list (reported after loading).
    private(set) var undeclared: [String] = []
    /// File system id → the object implementing it (ADR 0019).
    private(set) var providers: [String: JSValue] = [:]
    /// File systems registered but not listed in the manifest (reported after loading).
    private(set) var undeclaredProviders: [String] = []
    /// `true` while a command runs; operations outside a command are refused.
    private(set) var isRunningCommand = false
    private(set) var actions: [PluginAction] = []
    private(set) var messages: [String] = []
    /// The first misuse of the API in this call. It fails the call even if the script caught the
    /// JavaScript exception, so a plugin can't half-submit by swallowing errors.
    private(set) var failure: PluginError?

    init(manifest: PluginManifest) {
        self.manifest = manifest
    }

    func register(_ id: String, handler: JSValue) {
        if manifest.commands.contains(where: { $0.id == id }) {
            handlers[id] = handler
        } else {
            undeclared.append(id)
        }
    }

    func registerProvider(_ id: String, implementation: JSValue) {
        if manifest.providers.contains(where: { $0.id == id }) {
            providers[id] = implementation
        } else {
            undeclaredProviders.append(id)
        }
    }

    func begin() {
        isRunningCommand = true
        actions = []
        messages = []
        failure = nil
    }

    func end() {
        isRunningCommand = false
    }

    var result: PluginCallResult {
        PluginCallResult(actions: actions, messages: messages)
    }

    /// Records an operation. Returns the error to throw into JavaScript, if it is refused.
    func record(_ action: PluginAction, function: String) -> PluginError? {
        let refusal: PluginError? = if !manifest.allows(.operations) {
            .permissionDenied(.operations)
        } else if !isRunningCommand {
            .invalidArgument(function: function, reason: String(
                localized: "operations can only be requested while a command runs", bundle: .module
            ))
        } else if actions.count >= Self.maxActions {
            .invalidArgument(function: function, reason: String(
                localized: "too many operations in one command", bundle: .module
            ))
        } else {
            nil
        }
        guard let refusal else {
            actions.append(action)
            return nil
        }
        return fail(refusal)
    }

    /// Records a message (extra ones in the same call are dropped).
    func show(_ text: String) {
        guard messages.count < Self.maxMessages else { return }
        messages.append(String(text.prefix(Self.maxMessageLength)))
    }

    /// Remembers the first failure of the call and returns it.
    func fail(_ error: PluginError) -> PluginError {
        if failure == nil, isRunningCommand {
            failure = error
        }
        return error
    }
}
