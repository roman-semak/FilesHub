import Foundation
import Network

/// A ``ByteChannel`` over a Network.framework TCP connection.
///
/// `NWConnection` reports through completion handlers on its dispatch queue.
/// `withCheckedThrowingContinuation` turns each callback into an `await`: the task suspends until
/// the handler calls `resume`, exactly once.
struct NWConnectionChannel: ByteChannel {
    let connection: NWConnection

    func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            let size = HTTPLimits.receiveSize
            connection.receive(minimumIncompleteLength: 1, maximumLength: size) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }
}

extension NWEndpoint {
    /// Whether this endpoint is 127.0.0.0/8 or ::1.
    var isLoopback: Bool {
        guard case let .hostPort(host, _) = self else { return false }
        switch host {
        case let .ipv4(address): return address.isLoopback
        case let .ipv6(address): return address.isLoopback
        case .name: return false // a peer is always an address; refuse anything else
        @unknown default: return false
        }
    }
}
