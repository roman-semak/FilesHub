import CCurl
import Foundation

/// One libcurl easy handle. curl keeps the FTP control connection (and TLS session) open on the
/// handle between transfers, so reusing it avoids logging in for every command.
///
/// Not thread-safe: each instance is used only on its ``FTPConnection``'s serial queue.
final class CurlEasy {
    /// What a transfer does with data and control-channel lines. Set per request.
    struct Callbacks {
        /// Received body bytes. Return `false` to abort the transfer.
        var write: ((Data) -> Bool)?
        /// Fill `buffer` with upload bytes; return the count, 0 at the end, or `nil` to abort.
        var read: ((UnsafeMutableRawBufferPointer) -> Int?)?
        /// One server reply line on the control connection (e.g. `250-…`).
        var header: ((String) -> Void)?
        /// Polled during the transfer; `true` aborts it (`CURLE_ABORTED_BY_CALLBACK`).
        var isCancelled: () -> Bool = { false }
    }

    /// Holds the callbacks behind a stable pointer that curl hands back to our C trampolines.
    private final class CallbackBox {
        var callbacks = Callbacks()
    }

    let handle: UnsafeMutableRawPointer
    private let box = CallbackBox()
    /// curl writes error details here. Allocated manually so its address stays valid for curl
    /// across calls (a Swift array's buffer address is only valid inside `withUnsafe…`).
    private let errorBuffer: UnsafeMutablePointer<CChar>

    init?() {
        guard CurlGlobal.initialized, let handle = curl_easy_init() else { return nil }
        self.handle = handle
        errorBuffer = .allocate(capacity: Int(CURL_ERROR_SIZE) + 1)
        errorBuffer.initialize(repeating: 0, count: Int(CURL_ERROR_SIZE) + 1)
    }

    deinit {
        curl_easy_cleanup(handle)
        errorBuffer.deallocate()
    }

    /// Clears options but keeps the open connection and the TLS session cache.
    func reset() {
        curl_easy_reset(handle)
        errorBuffer[0] = 0
    }

    func set(_ option: CURLoption, _ value: Int) {
        _ = dp_curl_setopt_long(handle, option, value)
    }

    func set(_ option: CURLoption, int64 value: Int64) {
        _ = dp_curl_setopt_int64(handle, option, curl_off_t(value))
    }

    /// curl copies string options, so the Swift string only has to live during the call.
    func set(_ option: CURLoption, _ value: String) {
        _ = dp_curl_setopt_string(handle, option, value)
    }

    func set(_ option: CURLoption, list: UnsafeMutablePointer<curl_slist>?) {
        _ = dp_curl_setopt_pointer(handle, option, list)
    }

    /// Runs the configured request on the calling thread (blocks until done).
    func perform(_ callbacks: Callbacks) -> CURLcode {
        box.callbacks = callbacks
        defer { box.callbacks = Callbacks() }
        // `Unmanaged.passUnretained` turns the box into a raw pointer for curl's `void *userdata`;
        // the trampolines turn it back. The box lives as long as `self`, so no retain is needed.
        let context = Unmanaged.passUnretained(box).toOpaque()
        errorBuffer[0] = 0
        _ = dp_curl_setopt_pointer(handle, CURLOPT_ERRORBUFFER, errorBuffer)
        _ = dp_curl_setopt_long(handle, CURLOPT_NOPROGRESS, 0)
        _ = dp_curl_setopt_progress_callback(handle, Self.progressTrampoline)
        _ = dp_curl_setopt_pointer(handle, CURLOPT_XFERINFODATA, context)
        if callbacks.write != nil {
            _ = dp_curl_setopt_data_callback(handle, CURLOPT_WRITEFUNCTION, Self.writeTrampoline)
            _ = dp_curl_setopt_pointer(handle, CURLOPT_WRITEDATA, context)
        }
        if callbacks.read != nil {
            _ = dp_curl_setopt_data_callback(handle, CURLOPT_READFUNCTION, Self.readTrampoline)
            _ = dp_curl_setopt_pointer(handle, CURLOPT_READDATA, context)
        }
        if callbacks.header != nil {
            _ = dp_curl_setopt_data_callback(handle, CURLOPT_HEADERFUNCTION, Self.headerTrampoline)
            _ = dp_curl_setopt_pointer(handle, CURLOPT_HEADERDATA, context)
        }
        return curl_easy_perform(handle)
    }

    /// The last FTP reply code (e.g. 550).
    var responseCode: Int {
        var code = 0
        _ = dp_curl_getinfo_long(handle, CURLINFO_RESPONSE_CODE, &code)
        return code
    }

    /// curl's detailed message for the last error, or its generic one.
    func errorMessage(_ code: CURLcode) -> String {
        let detail = String(cString: errorBuffer)
        return detail.isEmpty ? String(cString: curl_easy_strerror(code)) : detail
    }

    /// The server's certificate (DER) of the last TLS handshake, if `CURLOPT_CERTINFO` was on.
    var peerCertificate: Data? {
        var info: UnsafeMutablePointer<curl_certinfo>?
        guard dp_curl_getinfo_certinfo(handle, &info) == CURLE_OK, let info, info.pointee.num_of_certs > 0,
              var item = info.pointee.certinfo?[0]
        else { return nil }
        while true {
            let line = String(cString: item.pointee.data)
            if line.hasPrefix("Cert:") {
                return Self.derFromPEM(String(line.dropFirst(5)))
            }
            guard let next = item.pointee.next else { return nil }
            item = next
        }
    }

    static func derFromPEM(_ pem: String) -> Data? {
        let body = pem.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("-----") }
            .joined()
        return Data(base64Encoded: body)
    }

    // MARK: C trampolines

    // `@convention(c)` closures can't capture anything; they find the Swift callbacks through `context`.

    private static let writeTrampoline: dp_curl_data_callback = { buffer, size, count, context in
        guard let context, let buffer else { return 0 }
        let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
        let length = size * count
        guard let write = box.callbacks.write, write(Data(bytes: buffer, count: length)) else { return 0 }
        return length
    }

    private static let readTrampoline: dp_curl_data_callback = { buffer, size, count, context in
        guard let context, let buffer else { return Int(CURL_READFUNC_ABORT) }
        let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
        let target = UnsafeMutableRawBufferPointer(start: buffer, count: size * count)
        guard let read = box.callbacks.read, let written = read(target) else { return Int(CURL_READFUNC_ABORT) }
        return written
    }

    private static let headerTrampoline: dp_curl_data_callback = { buffer, size, count, context in
        guard let context, let buffer else { return 0 }
        let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
        let length = size * count
        let bytes = UnsafeRawBufferPointer(start: buffer, count: length)
        let line = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
        box.callbacks.header?(line.trimmingCharacters(in: .newlines))
        return length
    }

    private static let progressTrampoline: dp_curl_progress_callback = { context, _, _, _, _ in
        guard let context else { return 0 }
        let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
        return box.callbacks.isCancelled() ? 1 : 0
    }
}

/// curl's process-wide init. Must run before any handle is created, once.
enum CurlGlobal {
    static let initialized: Bool = curl_global_init(Int(CURL_GLOBAL_DEFAULT)) == CURLE_OK
}
