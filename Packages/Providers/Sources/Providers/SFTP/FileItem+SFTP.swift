import Citadel
import Core
import Foundation

extension FileItem {
    /// Builds an item from SFTP attributes. The kind comes from the POSIX mode bits (`S_IFMT`).
    init(path: VFSPath, sftp attributes: SFTPFileAttributes) {
        let mode = attributes.permissions
        let kind: FileKind = switch mode.map({ $0 & 0o170000 }) {
        case 0o040000: .directory
        case 0o100000, nil: .file
        case 0o120000: .symlink
        default: .other
        }
        self.init(
            path: path,
            kind: kind,
            size: kind == .file ? attributes.size.map { Int64(clamping: $0) } : nil,
            modified: attributes.accessModificationTime?.modificationTime,
            permissions: mode.map { UInt16($0 & 0o7777) }
        )
    }
}
