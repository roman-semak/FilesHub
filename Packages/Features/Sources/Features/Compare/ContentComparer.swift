import Core
import Foundation
import Operations
import VFS

/// Byte-by-byte comparison of two files, possibly on different providers.
///
/// Both files are read as streams at the same time and compared chunk by chunk, so memory stays at
/// about one chunk per side whatever the file size. It stops at the first difference; leaving the
/// loop drops both stream iterators, which cancels the reads.
enum ContentComparer {
    /// `true` when both files have the same bytes. `onBytes` gets the number of bytes checked so far.
    static func equal(
        _ left: Location,
        _ right: Location,
        onBytes: (Int64) -> Void = { _ in }
    ) async throws -> Bool {
        var leftChunks = left.provider.read(left.path, range: nil).makeAsyncIterator()
        var rightChunks = right.provider.read(right.path, range: nil).makeAsyncIterator()
        var leftBuffer = Data()
        var rightBuffer = Data()
        var leftDone = false
        var rightDone = false
        var checked: Int64 = 0
        while true {
            try Task.checkCancellation()
            if leftBuffer.isEmpty, !leftDone {
                if let chunk = try await leftChunks.next() {
                    leftBuffer = chunk
                } else {
                    leftDone = true
                }
            }
            if rightBuffer.isEmpty, !rightDone {
                if let chunk = try await rightChunks.next() {
                    rightBuffer = chunk
                } else {
                    rightDone = true
                }
            }
            // A stream ends early (returns `nil`) when the task is cancelled, which would look like
            // "one file is shorter" or "equal". Check before trusting the end.
            try Task.checkCancellation()
            switch (leftBuffer.isEmpty, rightBuffer.isEmpty) {
            case (true, true) where leftDone && rightDone:
                return true
            case (true, false) where leftDone, (false, true) where rightDone:
                return false // one file is longer
            case (false, false):
                let count = min(leftBuffer.count, rightBuffer.count)
                guard leftBuffer.prefix(count) == rightBuffer.prefix(count) else { return false }
                leftBuffer.removeFirst(count)
                rightBuffer.removeFirst(count)
                checked += Int64(count)
                onBytes(checked)
            default:
                continue // an empty chunk; read on
            }
        }
    }
}
