import Core
import Foundation
import VFS

/// Why a folder compare could not run.
public enum CompareError: Error, Sendable, LocalizedError {
    /// One of the compared folders can't be listed. The underlying error is kept.
    case cannotList(CompareSide, VFSError)
    /// Both sides are the same folder, or one is inside the other. Syncing them would copy a
    /// folder into itself or delete what it copies.
    case overlapping(VFSPath)

    public var errorDescription: String? {
        switch self {
        case let .cannotList(side, error):
            let reason = error.localizedDescription
            return side == .left
                ? String(localized: "The left folder can’t be read: \(reason)", bundle: .module)
                : String(localized: "The right folder can’t be read: \(reason)", bundle: .module)
        case let .overlapping(path):
            return String(
                localized: "“\(path.name)” can’t be compared with itself or with a folder inside it.",
                bundle: .module
            )
        }
    }
}
