import Core
import Foundation
import os
import VFS

/// A file opened for viewing: its metadata, what it looks like, and a paged reader over it.
public struct ViewerFile: Sendable {
    /// The file's metadata when it was opened.
    public let item: FileItem
    /// What the first bytes look like.
    public let kind: ViewerContentKind
    /// Reads any part of the file, page by page.
    public let reader: PagedFileReader

    /// The file's size in bytes (0 if the provider didn't say).
    public var size: Int64 {
        reader.size
    }

    /// Whether the file is too big to load whole: then text is shown in windows and can't be edited.
    public var isPaged: Bool {
        size > TextDocumentLoader.wholeFileLimit
    }
}

/// Opens files for the viewer and loads text documents for the editor, through any provider.
///
/// Small files (up to ``wholeFileLimit``) are loaded whole and can be edited; larger ones are only
/// ever read page by page (see ``PagedFileReader``), so a 10 GB log opens as fast as a small one.
public struct TextDocumentLoader: Sendable {
    /// Files up to this size are loaded whole (and are editable): 16 MB.
    public static let wholeFileLimit: Int64 = 16 * 1024 * 1024
    /// Images up to this size are shown as images; larger ones as hex.
    public static let imageLimit: Int64 = 256 * 1024 * 1024

    private static let logger = Logger(subsystem: "app.dualpane", category: "viewer")
    private let provider: any FileSystemProvider
    private let pageSize: Int

    /// - Parameter pageSize: bytes per ranged read for large files.
    public init(provider: any FileSystemProvider, pageSize: Int = 1024 * 1024) {
        self.provider = provider
        self.pageSize = pageSize
    }

    /// Looks at the file: metadata and its first bytes.
    /// - Throws: ``ViewerError/notAFile(name:)`` for folders, or the provider's error.
    public func open(_ path: VFSPath) async throws -> ViewerFile {
        let item = try await provider.stat(path)
        guard item.kind != .directory else { throw ViewerError.notAFile(name: path.name) }
        let reader = PagedFileReader(provider: provider, path: path, size: item.size ?? 0, pageSize: pageSize)
        let sample = try await reader.bytes(in: 0 ..< Int64(ContentSniffer.sampleSize))
        var kind = ContentSniffer.classify(sample)
        if kind == .image, reader.size > Self.imageLimit {
            kind = .binary
        }
        Self.logger.debug("Opened a file for viewing, \(reader.size, privacy: .public) bytes")
        return ViewerFile(item: item, kind: kind, reader: reader)
    }

    /// Loads a whole text file. A `nil` encoding means: detect it.
    /// - Throws: ``ViewerError/tooLargeToEdit(name:limit:)`` above ``wholeFileLimit``,
    ///   ``ViewerError/cannotDecode(encoding:)``, or the provider's error.
    public func loadDocument(_ path: VFSPath, encoding: TextEncoding? = nil) async throws -> TextDocument {
        let item = try await provider.stat(path)
        guard item.kind != .directory else { throw ViewerError.notAFile(name: path.name) }
        if let size = item.size, size > Self.wholeFileLimit {
            throw ViewerError.tooLargeToEdit(name: path.name, limit: Self.wholeFileLimit)
        }
        let data = try await provider.readAll(path)
        return try TextDocument.decode(data, path: path, encoding: encoding, stamp: FileStamp(item))
    }

    /// The bytes of an image file (at most ``imageLimit``).
    public func loadImageData(_ file: ViewerFile) async throws -> Data {
        guard file.size <= Self.imageLimit else { throw ViewerError.binaryFile(name: file.item.name) }
        return try await file.reader.bytes(in: 0 ..< file.size)
    }
}
