import Foundation

/// A pending write. The data stays invisible at the destination until ``commit()``.
///
/// Local providers write to a `.<name>.dpart` temp file and rename it atomically. Object stores
/// complete a multipart upload. Either way, an interrupted copy never leaves a truncated file
/// under the real name.
public protocol FileWriter: Sendable {
    /// Appends a chunk.
    func write(_ data: Data) async throws
    /// Atomically publishes the written data at the destination. The writer cannot be used afterwards.
    func commit() async throws
    /// Discards everything written so far. It is safe to call more than once and after a failure.
    func abort() async
}
