import Core
import Foundation
import os

extension FileItem {
    /// Builds an item from `lstat`/`fstatat` results. Symlinks are described, not followed.
    init(path: VFSPath, stat info: Darwin.stat, symlinkTarget: String?) {
        let kind: FileKind = switch info.st_mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .directory
        case S_IFLNK: .symlink
        default: .other
        }
        self.init(
            path: path,
            kind: kind,
            size: kind == .directory ? nil : Int64(info.st_size),
            modified: Date(info.st_mtimespec),
            created: Date(info.st_birthtimespec),
            permissions: UInt16(info.st_mode & 0o7777),
            isHidden: path.name.hasPrefix(".") || info.st_flags & UInt32(UF_HIDDEN) != 0,
            symlinkTarget: symlinkTarget
        )
    }
}

extension Date {
    init(_ time: timespec) {
        self.init(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }
}

/// Reads a symlink's raw target. `dirFD` + relative `name` avoids rebuilding the full path per entry.
func readLinkTarget(dirFD: Int32 = AT_FDCWD, _ name: String) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
    let count = readlinkat(dirFD, name, &buffer, Int(PATH_MAX))
    guard count >= 0 else { return nil }
    return decodeFileSystemName(buffer[0 ..< count].map { UInt8(bitPattern: $0) })
}

/// Decodes a name returned by the kernel. APFS and HFS+ only store valid UTF-8, but SMB, FAT or
/// disk images can return invalid bytes. Those are decoded lossily (U+FFFD) and logged as a fault,
/// because a lossy name can't be used to open the file again. M2 will surface this in the UI.
func decodeFileSystemName(_ bytes: some Collection<UInt8>) -> String {
    if let name = String(bytes: bytes, encoding: .utf8) {
        return name
    }
    Logger.local.fault("File name is not valid UTF-8 (\(bytes.count) bytes); decoded lossily")
    return String(decoding: bytes, as: UTF8.self) // swiftlint:disable:this optional_data_string_conversion
}
