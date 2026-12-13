import Foundation
import JavaScriptCore
import VFS

/// Asynchronous file system calls into a provider plugin (ADR 0019).
///
/// A call enters JavaScript once (under the CPU watchdog) and then waits, *without* holding the
/// actor, for the script's promise. While it waits, the actor delivers request results into the
/// context, each delivery again a short watchdog-limited entry. The call ends when its promise
/// settles, when ``PluginLimits/callTimeout`` passes, when the caller's task is cancelled or when
/// the plugin is shut down; whatever comes later is ignored. It never ends with success unless
/// the script's promise fulfilled.
extension PluginRuntime {
    /// Methods every provider must have, and the groups of optional ones with what they enable.
    static let requiredMethods = ["list", "stat", "read"]
    static let optionalMethods: [([String], ProviderCapabilities)] = [
        (["openWrite", "writeChunk", "commitWrite", "abortWrite"], .write),
        (["makeDirectory"], .makeDirectory),
        (["move"], .move),
        (["delete"], .delete),
    ]

    /// What file system `id` supports, `nil` if the plugin doesn't provide it.
    public func capabilities(ofProvider id: String) -> ProviderCapabilities? {
        providerCapabilities[id]
    }

    /// Calls `method` of file system `providerID` with `arguments` and waits for its result.
    /// - Throws: ``PluginCallFailure`` when the script rejects or throws, ``PluginError`` for a
    ///   timeout or a stopped plugin, ``PluginValueError`` for an oversized result, and
    ///   `CancellationError` when the calling task is cancelled.
    public func callProvider(
        _ providerID: String,
        _ method: String,
        _ arguments: [PluginValue]
    ) async throws -> PluginValue {
        guard !isShutDown else { throw PluginError.notEnabled(plugin.id) }
        guard let target = recorder.providers[providerID] else { throw PluginError.noHandler(providerID) }
        let id = bridge.makeID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                begin(id, target: target, method: method, arguments: arguments, continuation: continuation)
            }
        } onCancel: {
            Task { await self.end(id, with: .failure(CancellationError())) }
        }
    }

    /// Stops the plugin's file systems: pending calls fail, requests are cancelled, new calls are
    /// refused. Used when the plugin is turned off or reloaded.
    public func shutDown() {
        markShutDown()
        bridge.failAll(PluginError.notEnabled(plugin.id))
    }

    private func begin(
        _ id: UInt64, target: JSValue, method: String, arguments: [PluginValue],
        continuation: CheckedContinuation<PluginValue, any Error>
    ) {
        guard !Task.isCancelled else {
            continuation.resume(throwing: CancellationError())
            return
        }
        let limits = bridge.limits
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: limits.callTimeout)
            guard !Task.isCancelled else { return }
            let seconds = Double(limits.callTimeout.components.seconds)
            await self?.end(id, with: .failure(PluginError.timedOut(seconds: seconds)))
        }
        bridge.register(id, continuation: continuation, timeout: timeout)
        let fulfilled: @convention(block) (JSValue) -> Void = { [weak bridge] value in
            guard let bridge else { return }
            var converter = PluginValueConverter(
                maxNodes: limits.maxPageItems * 16 + 1024,
                maxBytes: max(limits.readChunkSize, limits.maxResponseBytes) + (1 << 20)
            )
            do throws(PluginValueError) {
                try bridge.complete(id, with: .success(converter.copy(value)))
            } catch {
                bridge.complete(id, with: .failure(error))
            }
        }
        let rejected: @convention(block) (JSValue) -> Void = { [weak bridge] reason in
            bridge?.complete(id, with: .failure(PluginAsyncBridge.failure(from: reason)))
        }
        let jsArguments = PluginValueConverter.javaScript(.array(arguments), in: context)
        bridge.currentCall = id
        defer { bridge.currentCall = nil }
        do throws(PluginError) {
            try evaluate { [bridge] _ in
                bridge.invoke?.call(withArguments: [
                    target, method, jsArguments as Any,
                    unsafeBitCast(fulfilled, to: AnyObject.self), unsafeBitCast(rejected, to: AnyObject.self),
                ])
            }
        } catch {
            bridge.complete(id, with: .failure(error))
        }
    }

    func end(_ id: UInt64, with result: Result<PluginValue, any Error>) {
        bridge.complete(id, with: result)
    }

    /// Resolves (or rejects) the script's promise of request `id`, as part of the call that made it.
    func deliver(_ id: UInt64, _ result: Result<PluginFetchResponse, PluginNetworkError>) {
        guard !isShutDown, let fetch = bridge.takeFetch(id) else { return }
        bridge.currentCall = fetch.callID
        defer { bridge.currentCall = nil }
        do throws(PluginError) {
            try evaluate { [bridge] context in
                switch result {
                case let .success(answer):
                    fetch.resolve.call(withArguments: [Self.responseValue(answer, bridge: bridge, in: context) as Any])
                case let .failure(error):
                    fetch.reject.call(withArguments: [bridge.error(error, in: context) as Any])
                }
            }
        } catch {
            // The script's handlers ran out of CPU time: the call that is waiting fails.
            bridge.complete(fetch.callID, with: .failure(error))
        }
    }

    /// `{ status, ok, url, headers, bytes, text(), json() }`, frozen.
    private static func responseValue(
        _ answer: PluginFetchResponse, bridge: PluginAsyncBridge, in context: JSContext
    ) -> JSValue? {
        let headers = PluginValueConverter.javaScript(
            .object(answer.response.headers.mapValues { .string($0) }), in: context
        )
        return bridge.makeResponse?.call(withArguments: [
            answer.response.status, answer.url.absoluteString, headers as Any,
            PluginBytes.make(answer.response.body, in: context) as Any,
        ])
    }

    /// Checks that each declared file system was registered with the required methods, and works
    /// out its capabilities from the optional ones (a write group must be complete).
    func checkProviders() throws(PluginError) -> [String: ProviderCapabilities] {
        var result: [String: ProviderCapabilities] = [:]
        for declared in plugin.manifest.providers {
            guard let target = recorder.providers[declared.id] else { throw .noProvider(declared.id) }
            let has = { (name: String) in
                target.forProperty(name).map(PluginValueConverter.isFunction) ?? false
            }
            if let missing = Self.requiredMethods.first(where: { !has($0) }) {
                throw .incompleteProvider(id: declared.id, missing: missing)
            }
            var capabilities: ProviderCapabilities = [.randomAccess]
            for (names, capability) in Self.optionalMethods {
                let present = names.filter(has)
                if present.count == names.count {
                    capabilities.insert(capability)
                } else if let missing = names.first(where: { !has($0) }), !present.isEmpty {
                    throw .incompleteProvider(id: declared.id, missing: missing)
                }
            }
            result[declared.id] = capabilities
        }
        return result
    }
}
