import Foundation
import JavaScriptCore

/// The parts of `dualpane` for provider plugins (ADR 0019): `registerProvider`, `fetch` (only with
/// the `network` permission), `error(code, message)` and text / base64 helpers. JavaScriptCore has
/// no `TextEncoder`, `btoa` or `fetch` of its own.
extension PluginAPI {
    private typealias Function1 = @convention(block) (JSValue) -> JSValue?
    private typealias Function2 = @convention(block) (JSValue, JSValue) -> JSValue?

    static func installProviderAPI(
        on api: JSValue, recorder: PluginCallRecorder, bridge: PluginAsyncBridge
    ) {
        let register: Function2 = { [weak recorder] id, implementation in
            guard let recorder else { return nil }
            guard id.isString, implementation.isObject else {
                throwError("registerProvider expects a file system id and an object")
                return nil
            }
            recorder.registerProvider(id.toString(), implementation: implementation)
            return nil
        }
        let makeError: Function2 = { [weak bridge] code, message in
            let text = message.isString ? message.toString() ?? "" : ""
            return bridge?.makeError?.call(withArguments: [text, code.isString ? code.toString() as Any : NSNull()])
        }
        setFunction(register, "registerProvider", on: api)
        setFunction(makeError, "error", on: api)
        installTextHelpers(on: api)
        if recorder.manifest.allows(.network) {
            let fetch: Function2 = { [weak bridge] url, options in
                guard let bridge, let context = JSContext.current() else { return nil }
                switch fetchRequest(url, options) {
                case let .success(request):
                    return bridge.startFetch(request, in: context)
                case let .failure(error):
                    return JSValue(newPromiseRejectedWithReason: bridge.error(error, in: context) as Any, in: context)
                }
            }
            setFunction(fetch, "fetch", on: api)
        }
    }

    private static func installTextHelpers(on api: JSValue) {
        let encode: Function1 = { text in
            guard let context = JSContext.current() else { return nil }
            return PluginBytes.make(Data((text.isString ? text.toString() ?? "" : "").utf8), in: context)
        }
        let decode: Function1 = { decodeUTF8($0) }
        let toBase64: Function1 = { value in
            let data = PluginBytes.data(from: value) ?? (value.isString ? Data((value.toString() ?? "").utf8) : nil)
            guard let data else {
                throwError("toBase64 expects bytes or a string")
                return nil
            }
            return JSValue(object: data.base64EncodedString(), in: JSContext.current())
        }
        let fromBase64: Function1 = { text in
            guard let context = JSContext.current(), text.isString,
                  let data = Data(base64Encoded: text.toString() ?? "", options: .ignoreUnknownCharacters)
            else {
                throwError("fromBase64 expects base64 text")
                return nil
            }
            return PluginBytes.make(data, in: context)
        }
        setFunction(encode, "encodeText", on: api)
        setFunction(decode, "decodeText", on: api)
        setFunction(toBase64, "toBase64", on: api)
        setFunction(fromBase64, "fromBase64", on: api)
    }

    /// The UTF-8 text of `bytes`; throws into the script when they aren't bytes or valid UTF-8.
    static func decodeUTF8(_ bytes: JSValue) -> JSValue? {
        guard let data = PluginBytes.data(from: bytes), let text = String(bytes: data, encoding: .utf8) else {
            throwError("expected bytes of UTF-8 text")
            return nil
        }
        return JSValue(object: text, in: JSContext.current())
    }

    /// `fetch(url, { method, headers, body, redirect })` as a ``PluginFetchRequest``.
    static func fetchRequest(_ url: JSValue, _ options: JSValue) -> Result<PluginFetchRequest, PluginNetworkError> {
        guard url.isString, let text = url.toString() else { return .failure(.invalidURL) }
        var request = PluginFetchRequest(url: text)
        guard !options.isUndefined, !options.isNull else { return .success(request) }
        guard options.isObject else { return .failure(.invalidRequest("options must be an object")) }
        do throws(PluginNetworkError) {
            if let method = present(options, "method") {
                guard method.isString else { throw .invalidRequest("method must be a string") }
                request.method = method.toString() ?? ""
            }
            if let headers = present(options, "headers") {
                request.headers = try headerFields(headers)
            }
            if let body = present(options, "body") {
                request.body = try requestBody(body)
            }
        } catch {
            return .failure(error)
        }
        if let redirect = options.forProperty("redirect"), redirect.isString {
            request.followsRedirects = redirect.toString() != "manual"
        }
        return .success(request)
    }

    /// The property `key` of `object`, `nil` when it is missing, `undefined` or `null`.
    private static func present(_ object: JSValue, _ key: String) -> JSValue? {
        guard let value = object.forProperty(key), !value.isUndefined, !value.isNull else { return nil }
        return value
    }

    private static func headerFields(_ value: JSValue) throws(PluginNetworkError) -> [String: String] {
        var converter = PluginValueConverter(maxNodes: 200, maxBytes: 256 * 1024)
        guard case let .object(fields)? = try? converter.copy(value) else {
            throw .invalidRequest("headers must be an object of strings")
        }
        var result: [String: String] = [:]
        for (name, field) in fields {
            guard let string = field.string else { throw .invalidRequest("headers must be strings") }
            result[name] = string
        }
        return result
    }

    private static func requestBody(_ value: JSValue) throws(PluginNetworkError) -> PluginFetchRequest.Body {
        if value.isString {
            return .text(value.toString() ?? "")
        }
        guard let data = PluginBytes.data(from: value) else { throw .invalidRequest("body must be a string or bytes") }
        return .bytes(data)
    }

    /// Throws a JavaScript `TypeError` into the running script.
    private static func throwError(_ message: String) {
        guard let context = JSContext.current() else { return }
        context.exception = JSValue(newErrorFromMessage: message, in: context)
    }

    private static func setFunction(_ function: some Any, _ name: String, on object: JSValue) {
        // A block is an Objective-C object; `unsafeBitCast` hands it to JavaScriptCore as one.
        object.setObject(unsafeBitCast(function, to: AnyObject.self), forKeyedSubscript: name as NSString)
    }
}
