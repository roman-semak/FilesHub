import Core
import Foundation

/// Finder's metadata files, kept in memory for the life of a mount and never sent to the remote.
///
/// On a WebDAV volume macOS stores extended attributes and resource forks in AppleDouble files
/// (`._name`) and folder view settings in `.DS_Store`. Writing them to an SFTP server or a bucket
/// litters it with junk other users see; refusing them makes Finder fail copies with error -36.
/// So these names live here instead: Finder sees them consistently while mounted, the remote
/// never does, and they are gone after unmount (tags and quarantine flags set through the mount
/// are therefore not kept; ADR 0017). Remote files with these names are hidden from the mount.
actor MetadataOverlay {
    /// Largest single metadata file (AppleDouble files with big resource forks get refused, 507).
    static let maxFileSize = 8 * 1024 * 1024
    /// Total memory for one mount's metadata.
    static let maxTotalSize = 64 * 1024 * 1024

    private var files: [VFSPath: (data: Data, modified: Date)] = [:]
    private var totalSize = 0

    /// Whether `name` belongs to the overlay rather than the provider.
    nonisolated static func owns(_ name: String) -> Bool {
        name.hasPrefix("._") || reservedNames.contains(name)
    }

    /// Folders the system tries to create on volumes; refused (403), which macOS handles quietly.
    nonisolated static func isRefusedFolder(_ name: String) -> Bool {
        [".Trashes", ".Spotlight-V100", ".fseventsd", ".TemporaryItems", ".DocumentRevisions-V100"].contains(name)
    }

    private nonisolated static let reservedNames: Set<String> = [
        ".DS_Store", ".metadata_never_index", ".metadata_never_index_unless_rootfs", ".ql_disablethumbnails",
        ".localized",
    ]

    /// The item at `path`, if stored.
    func item(at path: VFSPath) -> FileItem? {
        files[path].map { FileItem(path: path, kind: .file, size: Int64($0.data.count), modified: $0.modified) }
    }

    /// The stored files directly inside `folder`.
    func items(in folder: VFSPath) -> [FileItem] {
        files.filter { $0.key.parent == folder }.map {
            FileItem(path: $0.key, kind: .file, size: Int64($0.value.data.count), modified: $0.value.modified)
        }
    }

    /// The content at `path`.
    func data(at path: VFSPath) -> Data? {
        files[path]?.data
    }

    /// Stores `data`. Returns `false` when it would exceed the limits.
    func store(_ data: Data, at path: VFSPath) -> Bool {
        let previous = files[path]?.data.count ?? 0
        guard data.count <= Self.maxFileSize, totalSize - previous + data.count <= Self.maxTotalSize else {
            return false
        }
        files[path] = (data, Date())
        totalSize += data.count - previous
        return true
    }

    /// Removes `path` and everything stored below it. Returns whether anything was removed.
    @discardableResult
    func remove(_ path: VFSPath) -> Bool {
        let doomed = files.keys.filter { $0.hasPrefix(path) }
        for key in doomed {
            totalSize -= files[key]?.data.count ?? 0
            files[key] = nil
        }
        return !doomed.isEmpty
    }

    /// Moves `from` and everything stored below it to `to` (a renamed folder keeps its `.DS_Store`).
    func move(_ from: VFSPath, to: VFSPath) {
        for (key, value) in files where key.hasPrefix(from) {
            files[key] = nil
            var components = to.components
            components.append(contentsOf: key.components.dropFirst(from.components.count))
            if let path = try? VFSPath("/" + components.joined(separator: "/")) {
                files[path] = value
            }
        }
    }
}
