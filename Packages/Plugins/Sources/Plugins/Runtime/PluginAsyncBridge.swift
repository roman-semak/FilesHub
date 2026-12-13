import Foundation
import JavaScriptCore

/// What a script's rejected promise or thrown error said: its `code` (e.g. `"notFound"`) and message.
public struct PluginCallFailure: Error, Sendable, Equatable, LocalizedError {
    /// The error's `code` property, if it is a string.
    public let code: String?
    /// The error's message (at most 500 characters).
    public let message: String

    /// Creates a failure.
    public init(code: String?, message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? {
        String(localized: "The plugin reported an error: \(message)", bundle: .module)
    }
}

/// The asynchronous half of a ``PluginRuntime``: file system calls waiting for their promise and
/// requests in flight (ADR 0019). Owned by the runtime and only touched on its executor (the
/// functions JavaScript calls run there too), so it needs no lock.
///
/// Every request is tagged with the call that was running when the script started it. That tag
/// follows promise chains, because a request's result is delivered while its call is marked
/// current again. When a call ends (settled, timed out or cancelled), its requests are cancelled
/// and later requests from its leftover promise chains are refused.
final class PluginAsyncBridge {
    struct PendingCall {
        let continuation: CheckedContinuation<PluginValue, any Error>
        let timeout: Task<Void, Never>
    }

    struct PendingFetch {
        let callID: UInt64
        let resolve: JSValue
        let reject: JSValue
        var task: Task<Void, Never>?
    }

    let limits: PluginLimits
    private(set) var calls: [UInt64: PendingCall] = [:]
    private(set) var fetches: [UInt64: PendingFetch] = [:]
    /// The call whose JavaScript is running right now, if any.
    var currentCall: UInt64?
    private var nextID: UInt64 = 0
    /// Starts a request's Swift task; set by the runtime when it loads.
    var spawn: ((UInt64, PluginFetchRequest) -> Task<Void, Never>)?
    /// JavaScript helpers made before `main.js` runs, so a script can't replace them.
    var invoke: JSValue?
    var makeResponse: JSValue?
    var makeError: JSValue?

    init(limits: PluginLimits) {
        self.limits = limits
    }

    func makeID() -> UInt64 {
        nextID += 1
        return nextID
    }

    func register(_ id: UInt64, continuation: CheckedContinuation<PluginValue, any Error>, timeout: Task<Void, Never>) {
        calls[id] = PendingCall(continuation: continuation, timeout: timeout)
    }

    /// Ends call `id` (once; later results are ignored) and cancels its requests.
    func complete(_ id: UInt64, with result: Result<PluginValue, any Error>) {
        guard let call = calls.removeValue(forKey: id) else { return }
        call.timeout.cancel()
        for (fetchID, fetch) in fetches where fetch.callID == id {
            fetch.task?.cancel()
            fetches[fetchID] = nil
        }
        call.continuation.resume(with: result)
    }

    /// Ends every call with `error` (the plugin was turned off or reloaded).
    func failAll(_ error: any Error) {
        for id in calls.keys.sorted() {
            complete(id, with: .failure(error))
        }
        for fetch in fetches.values {
            fetch.task?.cancel()
        }
        fetches = [:]
    }

    /// A promise for `request`, started in the background. Refused (rejected promise) outside a
    /// running call or past the concurrency limit.
    func startFetch(_ request: PluginFetchRequest, in context: JSContext) -> JSValue? {
        guard let callID = currentCall, calls[callID] != nil else {
            return rejected(.notAllowedNow, in: context)
        }
        guard fetches.count < limits.maxConcurrentFetches else {
            return rejected(.tooManyRequests, in: context)
        }
        let id = makeID()
        var callbacks: (JSValue, JSValue)?
        let promise = JSValue(newPromiseIn: context) { resolve, reject in
            if let resolve, let reject {
                callbacks = (resolve, reject)
            }
        }
        guard let promise, let callbacks else { return nil }
        fetches[id] = PendingFetch(callID: callID, resolve: callbacks.0, reject: callbacks.1)
        fetches[id]?.task = spawn?(id, request)
        return promise
    }

    /// Removes and returns request `id`, if its call is still running.
    func takeFetch(_ id: UInt64) -> PendingFetch? {
        guard let fetch = fetches.removeValue(forKey: id), calls[fetch.callID] != nil else { return nil }
        return fetch
    }

    /// A JavaScript `Error` with `code`.
    func error(_ error: PluginNetworkError, in context: JSContext) -> JSValue? {
        makeError?.call(withArguments: [error.localizedDescription, error.code])
            ?? JSValue(newErrorFromMessage: error.localizedDescription, in: context)
    }

    private func rejected(_ failure: PluginNetworkError, in context: JSContext) -> JSValue? {
        JSValue(newPromiseRejectedWithReason: error(failure, in: context) as Any, in: context)
    }

    /// The failure a rejection `reason` describes.
    static func failure(from reason: JSValue) -> PluginCallFailure {
        let code = reason.isObject ? reason.forProperty("code").flatMap { $0.isString ? $0.toString() : nil } : nil
        let messageValue = reason.isObject ? reason.forProperty("message") : nil
        let message = messageValue.flatMap { $0.isString ? $0.toString() : nil } ?? reason.toString() ?? ""
        return PluginCallFailure(code: code.map { String($0.prefix(64)) }, message: String(message.prefix(500)))
    }

    /// Helpers evaluated before `main.js`. `invoke` calls a provider method and reports its
    /// result (or a synchronous throw) through one promise, using the original `Promise`.
    static let helperSource = """
    (function () {
      var P = Promise, then = P.prototype.then, freeze = Object.freeze, parse = JSON.parse;
      return {
        invoke: function (target, name, args, ok, fail) {
          var p = new P(function (resolve) { resolve(target[name].apply(target, args)); });
          then.call(p, ok, fail);
        },
        makeError: function (message, code) { var e = new Error(message); e.code = code; return e; },
        makeResponse: function (decode) {
          return function (status, url, headers, bytes) {
            return freeze({ status: status, ok: status >= 200 && status < 300, url: url,
              headers: freeze(headers), bytes: bytes,
              text: function () { return decode(bytes); },
              json: function () { return parse(decode(bytes)); } });
          };
        }
      };
    })()
    """
}
