import Connections
import Core
import Foundation
import os
import VFS

/// The user's My Drive over the Drive API v3, signed in with OAuth (ADR 0013).
///
/// Drive is id-based: a path is resolved folder by folder through listings, which are cached in
/// the actor (see ``GoogleDriveTuning/listingLifetime``). Quirks, modelled rather than hidden:
/// - **Duplicate names.** A folder may hold several items with one name. All are listed, the
///   later ones numbered (`a.txt`, `a (2).txt`; see ``GoogleDriveNames``), and
///   ``isDuplicate(_:)`` tells which items share a name (the panes show it as a warning through
///   ``annotations(for:)``, see ``AnnotatingProvider``). Reading, renaming, trashing or deleting
///   one is fine (it is addressed by id); writing or copying onto such a name is refused with
///   ``GoogleDriveError/ambiguousName(_:)``, since it isn't clear which item is meant.
/// - **Google Docs, Sheets, Slides, Drawings** are listed as `.docx`, `.xlsx`, `.pptx`, `.pdf`
///   exports with an unknown size. They can be read, renamed (keeping the extension), copied,
///   trashed and deleted, but not overwritten. Other Workspace types are not listed (see
///   ``GoogleDriveExport``).
/// - **Shortcuts** show as their target: a folder shortcut lists the target folder, a file
///   shortcut reads the target. Moving, trashing or deleting one acts on the shortcut itself;
///   writing through one is refused.
/// - Reads are ranged requests on the revision that was current when the read started
///   (`headRevisionId`), so a file replaced mid-read is not mixed; if that revision is pruned
///   meanwhile, the read fails with ``GoogleDriveError/changedWhileReading(_:)``.
/// - `/` is allowed in Drive names and is shown as `／`.
/// - Only My Drive is shown; shared drives and "Shared with me" are not listed (yet).
/// - `delete` is permanent; ``trash(_:)`` uses Drive's own trash (restorable on drive.google.com
///   for 30 days), so ``trash(_:)`` reports no location to put the item back from.
/// - Rate-limited calls wait and are retried (see ``GoogleDriveClient``).
public actor GoogleDriveProvider: FileSystemProvider, NativeCopyingProvider, TrashingProvider {
    static let logger = Logger(subsystem: "app.dualpane", category: "gdrive")

    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [
        .readWrite, .randomAccess, .nativeCopy, .trash, .annotations,
    ]

    private let oauth: OAuthSession
    nonisolated let client: GoogleDriveClient
    /// Listings of folders, by path: how paths are resolved to ids.
    var listings: [VFSPath: DriveListing] = [:]

    /// Creates a provider for a saved Google Drive profile. Nothing is sent until the first call.
    public init(profile: ConnectionProfile, context: GoogleDriveConnectionContext) {
        id = profile.providerID
        oauth = OAuthSession(
            configuration: context.oauth, profileID: profile.id, secrets: context.secrets,
            browser: context.browser, http: context.http
        )
        client = GoogleDriveClient(
            oauth: oauth, endpoints: context.endpoints, tuning: context.tuning, sleep: context.sleep
        )
    }

    // MARK: Connection

    /// Signs in if needed (showing Google's page) and checks the account answers. Returns `/`.
    public func connect() async throws -> VFSPath {
        if await !oauth.isSignedIn() {
            try await oauth.signIn()
        }
        let client = client
        try await call(.root) { try await $0.call("GET", client.api("about", ["fields": "user"])) }
        return .root
    }

    /// Forgets cached listings. Each call is a separate HTTPS request; the sign-in stays saved.
    public func disconnect() {
        listings = [:]
    }

    /// Forgets the saved sign-in (the next call asks to sign in again).
    public func signOut() async throws {
        try await oauth.signOut()
    }

    /// Runs `body` with the client, mapping failures to errors about `path`. A `404` means the
    /// cached listings were out of date, so the parent's and those below `path` are dropped.
    @discardableResult
    func call<T: Sendable>(_ path: VFSPath, _ body: (GoogleDriveClient) async throws -> T) async throws -> T {
        do {
            return try await body(client)
        } catch let failure as GoogleDriveFailure {
            if failure.isNotFound {
                forget(path)
                if let parent = path.parent {
                    listings[parent] = nil
                }
            }
            throw failure.vfsError(path)
        }
    }

    // MARK: Duplicates

    /// Whether the item at `path` shares its Drive name with another item in its folder (it is
    /// listed as `name` or `name (2)`…). The panes learn it through ``annotations(for:)``.
    public func isDuplicate(_ path: VFSPath) async throws -> Bool {
        guard let parent = path.parent else { return false }
        let listing = try await listing(parent)
        guard listing.nodes[path.name] != nil else { throw VFSError.notFound(path) }
        return listing.sharesName(path.name)
    }

    // MARK: Listing

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // A listing the user asked for is always fresh, and refreshes the cache.
                    _ = try await self.fetchListing(path) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        try await node(path).item(at: path)
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}
