import Foundation
import Network
import os

/// A local TCP relay to a server that a test can cut, to simulate a dropped connection
/// (Wi-Fi gone, server restarted) without touching connections of other tests.
///
/// Network.framework calls back on a `DispatchQueue`; that's the C/ObjC-API exception CLAUDE.md
/// allows. Mutable state sits behind a lock, hence `@unchecked Sendable`.
final class TCPRelay: @unchecked Sendable {
    private let listener: NWListener
    private let target: NWEndpoint
    private let queue = DispatchQueue(label: "app.dualpane.tests.relay")
    private let connections = OSAllocatedUnfairLock(initialState: [NWConnection]())

    /// The local port to connect to instead of the server's.
    let port: UInt16

    /// Starts relaying `127.0.0.1:<port>` to `host:targetPort`.
    init(host: String, port targetPort: Int) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        let target = NWEndpoint.hostPort(
            host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(targetPort))
        )
        self.target = target
        let queue = queue, connections = connections
        // Must be set before `start`, or the listener fails with EINVAL.
        listener.newConnectionHandler = { client in
            Self.accept(client, target: target, queue: queue, connections: connections)
        }
        port = try await withCheckedThrowingContinuation { continuation in
            let once = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { state in
                let port: UInt16?
                let failure: (any Error)?
                switch state {
                case .ready: (port, failure) = (listener.port?.rawValue, nil)
                case let .failed(error): (port, failure) = (nil, error)
                default: return
                }
                guard once.withLock({ resumed in defer { resumed = true }; return !resumed }) else { return }
                if let port {
                    continuation.resume(returning: port)
                } else {
                    continuation.resume(throwing: failure ?? URLError(.cannotConnectToHost))
                }
            }
            listener.start(queue: queue)
        }
    }

    deinit {
        listener.cancel()
        cutAll()
    }

    /// Resets every relayed connection, as if the network went away. New connections still work.
    func cutAll() {
        let all = connections.withLock { all in
            defer { all.removeAll() }
            return all
        }
        for connection in all {
            connection.forceCancel()
        }
    }

    private static func accept(
        _ client: NWConnection,
        target: NWEndpoint,
        queue: DispatchQueue,
        connections: OSAllocatedUnfairLock<[NWConnection]>
    ) {
        let server = NWConnection(to: target, using: .tcp)
        connections.withLock { $0 += [client, server] }
        client.start(queue: queue)
        server.start(queue: queue)
        pump(from: client, to: server)
        pump(from: server, to: client)
    }

    private static func pump(from source: NWConnection, to sink: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                sink.send(content: data, completion: .contentProcessed { sendError in
                    if sendError == nil, !isComplete {
                        pump(from: source, to: sink)
                    } else {
                        source.forceCancel()
                        sink.forceCancel()
                    }
                })
            } else if isComplete || error != nil {
                source.forceCancel()
                sink.forceCancel()
            } else {
                pump(from: source, to: sink)
            }
        }
    }
}
