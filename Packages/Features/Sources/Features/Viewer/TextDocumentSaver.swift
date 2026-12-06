import Core
import Foundation
import os
import VFS

/// Saves edited text back through the provider without ever clobbering someone else's change.
///
/// Before writing it compares the file's size and modification date with the ones it had when it
/// was loaded. If they differ (or the file is gone) it throws ``ViewerError/changedOnDisk(name:)``
/// and the UI asks the user. The write itself goes through ``FileSystemProvider/write(_:options:)``,
/// which publishes the new content atomically (`.dpart` + rename, or a completed upload).
public struct TextDocumentSaver: Sendable {
    private static let logger = Logger(subsystem: "app.dualpane", category: "viewer")
    private let provider: any FileSystemProvider

    /// Creates a saver for files on `provider`.
    public init(provider: any FileSystemProvider) {
        self.provider = provider
    }

    /// Whether the file on disk still matches `document.stamp`.
    public func isUnchanged(_ document: TextDocument) async -> Bool {
        guard let current = try? await provider.stat(document.path) else { return false }
        return FileStamp(current) == document.stamp
    }

    /// Writes `text` (with `\n` breaks) in the document's encoding and line endings.
    /// - Parameter overwritingChanges: the user chose to replace a file that changed since loading.
    /// - Returns: the document as saved, with the new stamp.
    /// - Throws: ``ViewerError/changedOnDisk(name:)``, ``ViewerError/cannotEncode(encoding:)``,
    ///   or the provider's error. The file is untouched when it throws.
    public func save(
        _ text: String,
        as document: TextDocument,
        overwritingChanges: Bool = false
    ) async throws -> TextDocument {
        let data = try document.encoded(text)
        let current: FileItem?
        do {
            current = try await provider.stat(document.path)
        } catch VFSError.notFound {
            current = nil
        }
        if !overwritingChanges, current.map(FileStamp.init) != document.stamp {
            throw ViewerError.changedOnDisk(name: document.path.name)
        }
        // Overwriting is the policy here: the user saves over the version they loaded (checked
        // above) or explicitly chose to replace a changed one.
        try await provider.writeAll(
            document.path, data: data,
            options: WriteOptions(overwrite: current != nil, expectedSize: Int64(data.count))
        )
        var saved = document
        saved.text = text
        saved.stamp = try await FileStamp(provider.stat(document.path))
        Self.logger.info("Saved a text file, \(data.count, privacy: .public) bytes")
        return saved
    }
}
