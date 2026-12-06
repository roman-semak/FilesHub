import Core
import Foundation
import VFS

/// ``ArchiveService`` on the system libarchive (ADR 0015): browse archives, create zip and tar.gz.
public struct LibArchiveService: ArchiveService {
    /// Extensions that open as a folder on Return. Ctrl+PageDown tries any file.
    static let browsableExtensions: [String] = [
        ".zip", ".jar", ".tar", ".tgz", ".tar.gz", ".tbz", ".tbz2", ".tar.bz2", ".txz", ".tar.xz",
        ".7z", ".gz", ".bz2", ".xz", ".rar", ".cpio",
    ]

    private let localProviderID: ProviderID?
    private let spoolDirectory: URL

    /// - Parameters:
    ///   - localProviderID: the provider whose paths are local POSIX paths; its archives are read
    ///     in place. Archives on any other provider are downloaded to `spoolDirectory` first.
    ///   - spoolDirectory: where those temporary copies go.
    public init(localProviderID: ProviderID?, spoolDirectory: URL = FileManager.default.temporaryDirectory) {
        self.localProviderID = localProviderID
        self.spoolDirectory = spoolDirectory
    }

    public func canOpen(name: String) -> Bool {
        let lower = name.lowercased()
        return Self.browsableExtensions.contains { lower.hasSuffix($0) && lower.count > $0.count }
    }

    public func open(_ item: FileItem, in provider: any FileSystemProvider) async throws -> any FileSystemProvider {
        guard item.kind != .directory else { throw VFSError.isADirectory(item.path) }
        let file: ArchiveFile = if provider.id == localProviderID {
            .local(URL(fileURLWithPath: item.path.string), displayName: item.name)
        } else {
            try await ArchiveFile.spool(item.path, from: provider, into: spoolDirectory)
        }
        do {
            return try await ArchiveProvider.open(file)
        } catch let error as ArchiveError {
            throw VFSError.underlying(path: item.path, error: error)
        }
    }

    public func makeEncoder(format: ArchiveFormat) throws -> any ArchiveEncoder {
        try LibArchiveEncoder(format: format)
    }
}
