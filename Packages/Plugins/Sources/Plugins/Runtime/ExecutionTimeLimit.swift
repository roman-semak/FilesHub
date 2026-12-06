import Foundation
import JavaScriptCore
import os

/// Stops a script that runs too long, using JavaScriptCore's watchdog
/// (`JSContextGroupSetExecutionTimeLimit`).
///
/// That function is exported by JavaScriptCore on every macOS we support but declared only in a
/// private header, so it is looked up at run time with `dlsym` instead of being linked: if a future
/// macOS dropped it, ``install(on:)`` fails and plugins refuse to run, rather than the app failing to
/// launch or scripts running without a limit. See ADR 0016.
///
/// The limit counts CPU time from each entry into JavaScript (each `evaluateScript` / `call`), so
/// it is a per-call limit. When it expires, JavaScriptCore asks the callback; answering `true`
/// throws an uncatchable termination error inside the script, which then unwinds and returns.
final class ExecutionTimeLimit: Sendable {
    /// `@convention(c)` makes these Swift function types match the C function pointers.
    private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (
        JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?
    ) -> Void

    /// The limit in seconds.
    let seconds: Double
    /// Set by the watchdog callback; read and reset by the runtime around each call.
    private let fired = OSAllocatedUnfairLock(initialState: false)

    init(seconds: Double) {
        self.seconds = seconds
    }

    /// Whether the watchdog stopped the last call.
    var didFire: Bool {
        fired.withLock { $0 }
    }

    /// Clears ``didFire`` before a call.
    func reset() {
        fired.withLock { $0 = false }
    }

    /// Arms the watchdog for every context of `context`'s group (one group per plugin).
    /// - Throws: ``PluginError/timeLimitUnavailable`` when the function can't be found.
    func install(on context: JSContext) throws(PluginError) {
        // RTLD_DEFAULT (-2) searches every loaded image; JavaScriptCore is linked by this package.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else {
            throw .timeLimitUnavailable
        }
        let setLimit = unsafeBitCast(symbol, to: SetLimit.self)
        let group = JSContextGetGroup(context.jsGlobalContextRef)
        // A C callback can't capture Swift values, so `self` travels as an unretained raw pointer.
        // The runtime owns this object for as long as the context exists, so the pointer stays valid.
        let info = Unmanaged.passUnretained(self).toOpaque()
        setLimit(group, seconds, { _, info in
            guard let info else { return true }
            Unmanaged<ExecutionTimeLimit>.fromOpaque(info).takeUnretainedValue().fired.withLock { $0 = true }
            return true
        }, info)
    }
}
