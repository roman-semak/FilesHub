import Core
import Foundation
import VFS

/// The items of one folder under their unique names (see ``GoogleDriveNames``).
struct DriveListing: Sendable {
    /// The folder itself; its ``DriveNode/contentID`` is the id its children name as parent.
    let folder: DriveNode
    /// When it was fetched.
    let fetched: ContinuousClock.Instant
    /// Items by their shown, unique name.
    private(set) var nodes: [String: DriveNode] = [:]
    /// How many items have each name before numbering: more than one means duplicates.
    private var nameCounts: [String: Int] = [:]

    init(folder: DriveNode, fetched: ContinuousClock.Instant = .now) {
        self.folder = folder
        self.fetched = fetched
    }

    mutating func insert(_ node: DriveNode, as name: String) {
        remove(name)
        nodes[name] = node
        nameCounts[node.shownName, default: 0] += 1
    }

    mutating func remove(_ name: String) {
        guard let old = nodes.removeValue(forKey: name) else { return }
        nameCounts[old.shownName, default: 1] -= 1
    }

    /// Whether the item named `name` shares its Drive name with another item here.
    func sharesName(_ name: String) -> Bool {
        nodes[name].map { (nameCounts[$0.shownName] ?? 0) > 1 } ?? false
    }

    /// How many items share their name with another one.
    var duplicateCount: Int {
        nameCounts.values.filter { $0 > 1 }.reduce(0, +)
    }
}

/// Resolving paths to Drive items, and keeping the listing cache in step with changes.
extension GoogleDriveProvider {
    /// The item at `path`. Throws ``VFSError/notFound(_:)`` when it isn't there.
    func node(_ path: VFSPath) async throws -> DriveNode {
        guard let parent = path.parent else { return .root }
        guard let node = try await listing(parent).nodes[path.name] else { throw VFSError.notFound(path) }
        return node
    }

    /// The listing of the folder at `path`, from the cache while it is fresh.
    func listing(_ path: VFSPath) async throws -> DriveListing {
        if let cached = listings[path], cached.fetched.duration(to: .now) < client.tuning.listingLifetime {
            return cached
        }
        return try await fetchListing(path) { _ in }
    }

    /// Lists the folder at `path` page by page, handing each page's items to `batch`, and caches it.
    func fetchListing(
        _ path: VFSPath, _ batch: @Sendable ([FileItem]) -> Void
    ) async throws -> DriveListing {
        let folder = try await node(path)
        guard folder.isFolder else { throw VFSError.notADirectory(path) }
        var listing = DriveListing(folder: folder)
        var namer = DriveNamer()
        var token: String?
        let pageSize = client.tuning.pageSize
        repeat {
            try Task.checkCancellation()
            let page = try await call(path) {
                try await $0.children(of: folder.contentID, pageSize: pageSize, pageToken: token)
            }
            var items: [FileItem] = []
            for file in page.files {
                guard let node = DriveNode(file) else { continue }
                let name = namer.assign(node.shownName)
                guard let child = try? path.appending(name) else {
                    Self.logger.notice("Skipped an item whose name can't be a path component")
                    continue
                }
                listing.insert(node, as: name)
                items.append(node.item(at: child))
            }
            if !items.isEmpty {
                batch(items)
            }
            token = page.nextPageToken
        } while token != nil
        if listing.duplicateCount > 0 {
            Self.logger.notice("\(listing.duplicateCount) items in a folder share their names; numbered")
        }
        listings[path] = listing
        return listing
    }

    /// Notes an item this provider just created or changed at `path`.
    func remember(_ file: DriveFile, at path: VFSPath) {
        guard let parent = path.parent, var listing = listings[parent], let node = DriveNode(file) else { return }
        listing.insert(node, as: path.name)
        listings[parent] = listing
    }

    /// Forgets the item at `path` and every listing at or below it.
    func forget(_ path: VFSPath) {
        if let parent = path.parent {
            listings[parent]?.remove(path.name)
        }
        listings = listings.filter { !$0.key.hasPrefix(path) }
    }

    /// Deletes the item with `id` if it is there, even if the current task was cancelled.
    func deleteQuietly(_ id: String) async {
        let client = client
        // An unstructured task doesn't inherit the cancellation, so the request is still sent.
        let cleanup = Task { try? await client.delete(id) }
        _ = await cleanup.value
    }

    /// The name to store for an item shown as `path.name`: a Workspace file's name loses its
    /// export extension, which it must keep.
    func storedName(for path: VFSPath, of source: DriveNode) throws -> String {
        guard let export = source.export else { return path.name }
        guard let name = export.storedName(for: path.name) else {
            throw VFSError.underlying(path: path, error: GoogleDriveError.exportExtensionRequired(export.fileExtension))
        }
        return name
    }

    /// Throws unless `existing` (the item at `path`) may be replaced by a write or a copy.
    func checkReplaceable(_ existing: DriveNode, at path: VFSPath, in listing: DriveListing, overwrite: Bool) throws {
        if existing.isFolder {
            throw VFSError.isADirectory(path)
        }
        if !overwrite {
            throw VFSError.alreadyExists(path)
        }
        if existing.export != nil {
            throw VFSError.underlying(path: path, error: GoogleDriveError.readOnlyExport(path.name))
        }
        if existing.isShortcut {
            throw VFSError.underlying(path: path, error: GoogleDriveError.shortcutIsReadOnly(path.name))
        }
        if listing.sharesName(path.name) {
            throw VFSError.underlying(path: path, error: GoogleDriveError.ambiguousName(existing.shownName))
        }
    }
}
