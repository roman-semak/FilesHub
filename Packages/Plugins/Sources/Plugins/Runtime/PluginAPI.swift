import Foundation
import JavaScriptCore
import os

/// Builds the `dualpane` global a plugin script sees. It is the plugin's only way out of its
/// context: JavaScriptCore on its own has no file, network, timer or module APIs, and nothing here
/// adds one. Operations are only recorded; the host submits them after the command returns.
enum PluginAPI {
    private static let logger = Logger(subsystem: "app.dualpane", category: "plugins")

    /// A Swift closure JavaScript can call. `@convention(block)` makes it an Objective-C block,
    /// which is what JavaScriptCore turns into a JS function.
    private typealias Function1 = @convention(block) (JSValue) -> JSValue?
    private typealias Function2 = @convention(block) (JSValue, JSValue) -> JSValue?

    /// Installs `dualpane` and `console` in `context` and returns the `dualpane` object.
    static func install(in context: JSContext, recorder: PluginCallRecorder) -> JSValue? {
        guard let api = JSValue(newObjectIn: context) else { return nil }
        api.setValue(PluginManifest.currentAPIVersion, forProperty: "apiVersion")
        // `weak`: the context keeps these functions alive and the runtime keeps the recorder;
        // a strong capture would form a cycle through the context.
        let register: Function2 = { [weak recorder] id, handler in
            guard let recorder else { return nil }
            guard id.isString, handler.isObject, handler.hasProperty("call") else {
                return raise(.invalidArgument(
                    function: "registerCommand",
                    reason: String(localized: "expects a command id and a function", bundle: .module)
                ), recorder: recorder)
            }
            recorder.register(id.toString(), handler: handler)
            return nil
        }
        let message: Function1 = { [weak recorder] text in
            recorder?.show(text.isUndefined ? "" : text.toString())
            return nil
        }
        set(register, "registerCommand", on: api)
        set(message, "showMessage", on: api)
        installOperations(on: api, recorder: recorder)
        context.setObject(api, forKeyedSubscript: "dualpane" as NSString)
        installConsole(in: context, pluginID: recorder.manifest.id)
        return api
    }

    private static func installOperations(on api: JSValue, recorder: PluginCallRecorder) {
        let copy: Function2 = { [weak recorder] items, folder in
            transfer("copy", items, folder, recorder) { .copy(items: $0, folder: $1) }
        }
        let move: Function2 = { [weak recorder] items, folder in
            transfer("move", items, folder, recorder) { .move(items: $0, folder: $1) }
        }
        let trash: Function1 = { [weak recorder] items in
            guard let recorder else { return nil }
            guard let paths = paths(items) else { return raise(badItems("trash"), recorder: recorder) }
            return submit(.trash(items: paths), "trash", recorder)
        }
        let mkdir: Function1 = { [weak recorder] path in
            guard let recorder else { return nil }
            guard path.isString else { return raise(badPath("mkdir"), recorder: recorder) }
            return submit(.makeDirectory(path: path.toString()), "mkdir", recorder)
        }
        let rename: Function2 = { [weak recorder] path, name in
            guard let recorder else { return nil }
            guard path.isString, name.isString else { return raise(badPath("rename"), recorder: recorder) }
            return submit(.rename(path: path.toString(), newName: name.toString()), "rename", recorder)
        }
        set(copy, "copy", on: api)
        set(move, "move", on: api)
        set(trash, "trash", on: api)
        set(mkdir, "mkdir", on: api)
        set(rename, "rename", on: api)
    }

    private static func transfer(
        _ function: String, _ items: JSValue, _ folder: JSValue, _ recorder: PluginCallRecorder?,
        make: ([String], String?) -> PluginAction
    ) -> JSValue? {
        guard let recorder else { return nil }
        guard let paths = paths(items) else { return raise(badItems(function), recorder: recorder) }
        guard folder.isUndefined || folder.isNull || folder.isString else {
            return raise(badPath(function), recorder: recorder)
        }
        let destination = folder.isString ? folder.toString() : nil
        return submit(make(paths, destination), function, recorder)
    }

    /// Records `action` and returns its description to JavaScript, or throws the refusal.
    private static func submit(_ action: PluginAction, _ function: String, _ recorder: PluginCallRecorder) -> JSValue? {
        if let refusal = recorder.record(action, function: function) {
            return raise(refusal, recorder: recorder)
        }
        return JSValue(object: description(of: action), in: JSContext.current())
    }

    /// The plain object a call returns, e.g. `{ type: "trash", items: ["/a"] }`.
    static func description(of action: PluginAction) -> [String: Any] {
        switch action {
        case let .copy(items, folder): ["type": "copy", "items": items, "folder": folder ?? NSNull()]
        case let .move(items, folder): ["type": "move", "items": items, "folder": folder ?? NSNull()]
        case let .trash(items): ["type": "trash", "items": items]
        case let .makeDirectory(path): ["type": "mkdir", "path": path]
        case let .rename(path, newName): ["type": "rename", "path": path, "newName": newName]
        }
    }

    /// One path or an array of paths, all strings, at least one.
    private static func paths(_ value: JSValue) -> [String]? {
        if value.isString {
            return [value.toString()]
        }
        guard value.isArray else { return nil }
        let count = Int(value.forProperty("length")?.toInt32() ?? 0)
        let items = (0 ..< count).compactMap { value.atIndex($0) }
        guard !items.isEmpty, items.count == count, items.allSatisfy(\.isString) else { return nil }
        return items.map { $0.toString() }
    }

    private static func badItems(_ function: String) -> PluginError {
        .invalidArgument(function: function, reason: String(
            localized: "expects a path or a non-empty array of paths", bundle: .module
        ))
    }

    private static func badPath(_ function: String) -> PluginError {
        .invalidArgument(function: function, reason: String(localized: "expects path strings", bundle: .module))
    }

    /// Throws `error` into the running script (as a JavaScript `Error`) and records it.
    private static func raise(_ error: PluginError, recorder: PluginCallRecorder) -> JSValue? {
        let recorded = recorder.fail(error)
        let context = JSContext.current()
        context?.exception = JSValue(newErrorFromMessage: recorded.localizedDescription, in: context)
        return nil
    }

    private static func set(_ function: some Any, _ name: String, on object: JSValue) {
        // A block is an Objective-C object; `unsafeBitCast` hands it to JavaScriptCore as one.
        object.setObject(unsafeBitCast(function, to: AnyObject.self), forKeyedSubscript: name as NSString)
    }

    /// `console.log` and friends go to the unified log, marked private (they may contain paths).
    private static func installConsole(in context: JSContext, pluginID: String) {
        guard let console = JSValue(newObjectIn: context) else { return }
        let log: @convention(block) () -> Void = {
            let parts = (JSContext.currentArguments() as? [JSValue] ?? []).map { $0.toString() ?? "" }
            logger.info("[\(pluginID, privacy: .public)] \(parts.joined(separator: " "), privacy: .private)")
        }
        for name in ["log", "info", "warn", "error", "debug"] {
            set(log, name, on: console)
        }
        context.setObject(console, forKeyedSubscript: "console" as NSString)
    }
}
