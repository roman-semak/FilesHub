import CArchive
import Core
import Foundation
import os

/// Everything listed in an archive, built once when it is opened.
///
/// Archives store a flat list of paths, often without entries for the folders on the way
/// (`a/b/c.txt` alone). The index adds those implicit folders, so every path can be listed.
struct ArchiveIndex: Sendable {
    /// One file, folder or link.
    struct Node: Sendable {
        var item: FileItem
        /// Position of the entry whose data this node reads (its own, or a hard link's target).
        /// `nil` for implicit folders.
        var ordinal: Int?
        var isEncrypted = false
    }

    private(set) var nodes: [VFSPath: Node] = [VFSPath.root: Node(item: FileItem(path: .root, kind: .directory))]
    private(set) var children: [VFSPath: [VFSPath]] = [:]
    /// Entry names that were refused (path traversal, absolute paths).
    private(set) var rejectedNames: [String] = []
    /// The smallest encrypted file: decrypting it is the cheapest way to check a password.
    private(set) var passwordProbe: (ordinal: Int, size: Int64)?
    /// Whether a password can decrypt this archive's encrypted entries (zip only).
    private(set) var supportsPasswords = false

    /// Reads every header of the archive at `url`. Checks for cancellation between entries.
    static func build(
        url: URL,
        displayName: String,
        legacy: ArchiveEntryName.LegacyEncoding,
        rawSingleFile: Bool
    ) throws -> ArchiveIndex {
        let reader = try ArchiveReader(
            url: url, displayName: displayName, legacy: legacy, rawSingleFile: rawSingleFile
        )
        var index = ArchiveIndex()
        var ordinal = 0
        while let header = try reader.next() {
            try Task.checkCancellation()
            if rawSingleFile {
                // A `.gz` holds one nameless stream: name it after the file, and count its size,
                // which gzip doesn't store reliably.
                let size = try Self.measure(reader)
                let name = Self.strippingCompressionExtension(displayName)
                try index.add(header, name: name, size: size, ordinal: ordinal)
                break
            }
            if let name = header.name {
                try index.add(header, name: name, size: header.size, ordinal: ordinal)
            }
            index.noteEncrypted(header, ordinal: ordinal)
            ordinal += 1
        }
        index.supportsPasswords = reader.supportsPasswords
        if !index.rejectedNames.isEmpty {
            Logger.archive.warning("Skipped \(index.rejectedNames.count) unsafe archive entries")
        }
        return index
    }

    /// The node at `path`.
    func node(_ path: VFSPath) -> Node? {
        nodes[path]
    }

    // MARK: Building

    private mutating func noteEncrypted(_ header: ArchiveReader.Header, ordinal: Int) {
        guard header.isEncrypted, Int32(header.fileType) & DP_AE_IFMT != DP_AE_IFDIR else { return }
        let size = header.size ?? .max
        if passwordProbe.map({ size < $0.size }) ?? true {
            passwordProbe = (ordinal, size)
        }
    }

    private mutating func add(_ header: ArchiveReader.Header, name: String, size: Int64?, ordinal: Int) throws {
        guard let components = ArchiveEntryName.components(of: name) else {
            rejectedNames.append(name)
            return
        }
        guard !components.isEmpty else { return } // the archive's own root ("./")
        var path = VFSPath.root
        for component in components {
            path = try path.appending(component)
        }
        let kind = Self.kind(of: header, name: name)
        var target = ordinal
        var itemSize = kind == .file ? size : nil
        if let link = header.hardlinkTarget, kind == .file {
            // A tar hard link has no data of its own: it reads the data of the entry it names.
            guard let linked = Self.path(of: link).flatMap({ nodes[$0] }), let linkedOrdinal = linked.ordinal else {
                return
            }
            target = linkedOrdinal
            itemSize = linked.item.size
        }
        let item = FileItem(
            path: path, kind: kind, size: itemSize, modified: header.modified,
            permissions: UInt16(truncatingIfNeeded: header.permissions), symlinkTarget: header.symlinkTarget
        )
        try insert(Node(item: item, ordinal: kind == .directory ? nil : target, isEncrypted: header.isEncrypted))
    }

    private mutating func insert(_ node: Node) throws {
        let path = node.item.path
        try addImplicitParents(of: path)
        if let existing = nodes[path] {
            // Later entries win, as when extracting; but a file never replaces a folder with content.
            if existing.item.kind == .directory, node.item.kind != .directory, !(children[path] ?? []).isEmpty {
                return
            }
            nodes[path] = node
            return
        }
        nodes[path] = node
        if let parent = path.parent {
            children[parent, default: []].append(path)
        }
    }

    private mutating func addImplicitParents(of path: VFSPath) throws {
        for ancestor in path.lineage.dropLast() where !ancestor.isRoot {
            if let existing = nodes[ancestor] {
                if existing.item.kind != .directory {
                    // `a` is a file but `a/b` exists: show `a` as the folder it has to be.
                    nodes[ancestor] = Node(item: FileItem(path: ancestor, kind: .directory))
                }
                continue
            }
            nodes[ancestor] = Node(item: FileItem(path: ancestor, kind: .directory))
            if let parent = ancestor.parent {
                children[parent, default: []].append(ancestor)
            }
        }
    }

    private static func kind(of header: ArchiveReader.Header, name: String) -> FileKind {
        switch Int32(header.fileType) & DP_AE_IFMT {
        case DP_AE_IFDIR: .directory
        case DP_AE_IFLNK: .symlink
        case DP_AE_IFREG: name.hasSuffix("/") ? .directory : .file
        case 0: name.hasSuffix("/") ? .directory : .file // raw streams and some old zips have no type
        default: .other
        }
    }

    private static func path(of name: String) -> VFSPath? {
        guard let components = ArchiveEntryName.components(of: name), !components.isEmpty else { return nil }
        return try? VFSPath("/" + components.joined(separator: "/"))
    }

    private static func measure(_ reader: ArchiveReader) throws -> Int64 {
        var total: Int64 = 0
        while true {
            try Task.checkCancellation()
            let chunk = try reader.readData(maxCount: 256 * 1024)
            if chunk.isEmpty {
                return total
            }
            total += Int64(chunk.count)
        }
    }

    /// `notes.txt.gz` → `notes.txt`.
    static func strippingCompressionExtension(_ name: String) -> String {
        for ext in [".gz", ".bz2", ".xz", ".z", ".lz", ".zst"] where name.lowercased().hasSuffix(ext) {
            let stem = String(name.dropLast(ext.count))
            return stem.isEmpty ? name : stem
        }
        return name
    }
}

extension Logger {
    static let archive = Logger(subsystem: "app.dualpane", category: "providers.archive")
}
