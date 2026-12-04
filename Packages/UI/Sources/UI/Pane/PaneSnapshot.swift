import Core
import Foundation
import VFS

/// What a pane's table shows: sorted rows, a version and how they differ from the previous version.
///
/// The table compares `version` numbers instead of whole arrays (100k elements) on every SwiftUI
/// update. A `diff` may only be applied incrementally if the table holds exactly `version - 1`.
public struct PaneSnapshot: Sendable {
    /// Increases by one with every published change.
    public let version: Int
    /// Rows in display order.
    public let rows: [FileItem]
    /// Difference from the snapshot with `version - 1`.
    public let diff: RowDiff

    /// The initial, empty snapshot.
    public static let empty = PaneSnapshot(version: 0, rows: [], diff: .reloadAll)
}

/// A user-presentable pane error.
public struct PaneError: Equatable, Sendable {
    /// Localized message.
    public let message: String
    /// `true` when the OS denied access. The UI then offers to open the Full Disk Access settings.
    public let isPermissionDenied: Bool

    init(_ error: any Error) {
        message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if case VFSError.permissionDenied = error {
            isPermissionDenied = true
        } else {
            isPermissionDenied = false
        }
    }
}
