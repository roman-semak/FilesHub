import Core
import Foundation
import Network
import os
import VFS

/// A WebDAV server on 127.0.0.1 that publishes one provider folder as `/<volume name>/`.
///
/// - Listens on a random free port of the loopback interface only, and drops connections whose
///   peer isn't a loopback address.
/// - Every request needs the mount's random credentials (Digest or Basic) and a `Host` naming
///   this server.
/// - Each connection is served by its own task; requests on one connection run in order.
public actor WebDAVServer {
    /// Errors starting the server.
    public enum StartError: Error, Sendable {
        /// The listener could not start (no free port, sockets unavailable…).
        case listenerFailed(String)
    }

    /// Most connections served at once. The system's WebDAV client opens a handful.
    static let maxConnections = 32

    /// The volume name, the first path component of ``url``.
    public nonisolated let volumeName: String
    private let handler: DAVHandler
    private let authenticator: RequestAuthenticator
    private var listener: NWListener?
    private var port: UInt16?
    private var connections: [ObjectIdentifier: (connection: NWConnection, task: Task<Void, Never>)] = [:]
    /// Network.framework delivers its callbacks on a dispatch queue (a C-level API requirement).
    /// Only those callbacks run there; request handling runs in Swift tasks.
    private let queue = DispatchQueue(label: "app.dualpane.mount.server")
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "mount")

    /// Creates a stopped server for `root` of `provider`.
    public init(provider: any FileSystemProvider, root: VFSPath, volumeName: String, credentials: MountCredentials) {
        self.volumeName = volumeName
        handler = DAVHandler(provider: provider, root: root, volumeName: volumeName)
        authenticator = RequestAuthenticator(credentials: credentials)
    }

    /// The URL to mount, `http://127.0.0.1:<port>/<volume>/`, once started. It carries no user info.
    public var url: URL? {
        port.flatMap { URL(string: "http://127.0.0.1:\($0)\(handler.paths.prefix)") }
    }

    /// Starts listening and returns ``url``. Calling it again returns the running server's URL.
    public func start() async throws -> URL {
        if let url {
            return url
        }
        let parameters = NWParameters.tcp
        // Bind to the loopback address only: the server can't be reached from the network at all.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.acceptLocalOnly = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw StartError.listenerFailed(error.localizedDescription)
        }
        // `[weak self]`: the listener must not keep a stopped server alive.
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        let port = try await Self.waitUntilReady(listener, queue: queue)
        self.listener = listener
        self.port = port
        guard let url else { throw StartError.listenerFailed("no port") }
        return url
    }

    /// Stops listening and closes every connection. In-flight uploads are aborted by their
    /// handlers (the body read fails), so nothing half-written is committed.
    public func stop() {
        listener?.cancel()
        listener = nil
        port = nil
        for (_, entry) in connections {
            entry.task.cancel()
            entry.connection.cancel()
        }
        connections.removeAll()
    }

    /// Number of open connections (for tests).
    var connectionCount: Int {
        connections.count
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, connection.endpoint.isLoopback, connections.count < Self.maxConnections else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        let session = HTTPSession(
            channel: NWConnectionChannel(connection: connection), handler: handler, authenticator: authenticator,
            allowedHosts: port.map { ["127.0.0.1:\($0)", "localhost:\($0)"] } ?? []
        )
        connection.start(queue: queue)
        let task = Task { [weak self] in
            await session.run()
            connection.cancel()
            await self?.closed(id)
        }
        connections[id] = (connection, task)
    }

    private func closed(_ id: ObjectIdentifier) {
        connections[id] = nil
    }

    /// Starts `listener` and waits for its port. A listener that fails later only logs: the mount
    /// then reports the server as unreachable, which the system's client handles.
    private static func waitUntilReady(_ listener: NWListener, queue: DispatchQueue) async throws -> UInt16 {
        let once = ResumeOnce<UInt16>()
        return try await withCheckedThrowingContinuation { continuation in
            once.set(continuation)
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    once.resume(.success(listener?.port?.rawValue ?? 0))
                case let .failed(error):
                    logger.error("WebDAV listener failed: \(error.localizedDescription, privacy: .public)")
                    once.resume(.failure(StartError.listenerFailed(error.localizedDescription)))
                case .cancelled:
                    once.resume(.failure(CancellationError()))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }
}

/// Resumes a continuation exactly once, from whichever callback comes first. A result that
/// arrives before the continuation is set (e.g. cancellation) is kept and delivered on `set`.
final class ResumeOnce<Value: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Value, any Error>?
        var early: Result<Value, any Error>?
        var isDone = false
    }

    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())

    func set(_ value: CheckedContinuation<Value, any Error>) {
        let early: Result<Value, any Error>? = state.withLockUnchecked { state in
            guard let early = state.early else {
                state.continuation = value
                return nil
            }
            state.early = nil
            return early
        }
        if let early {
            value.resume(with: early)
        }
    }

    func resume(_ result: Result<Value, any Error>) {
        let pending: CheckedContinuation<Value, any Error>? = state.withLockUnchecked { state in
            guard !state.isDone else { return nil }
            state.isDone = true
            guard let continuation = state.continuation else {
                state.early = result
                return nil
            }
            state.continuation = nil
            return continuation
        }
        pending?.resume(with: result)
    }
}
