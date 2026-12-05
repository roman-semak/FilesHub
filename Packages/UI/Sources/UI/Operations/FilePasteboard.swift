import AppKit
import Core
import Foundation

/// Reads and writes files on a pasteboard: ⌘C / ⌘V and drag and drop.
///
/// Every file is one pasteboard item with two representations:
/// - a file URL, so Finder and other apps understand local files;
/// - a private type with the provider id and path, so items of any provider (SFTP, S3…) can move
///   between our own panes.
enum FilePasteboard {
    static let itemType = NSPasteboard.PasteboardType("app.dualpane.item")

    /// What a pasteboard holds.
    enum Content: Equatable {
        /// Items from one of our panes.
        case items(provider: ProviderID, paths: [VFSPath])
        /// Local files from Finder or another app.
        case fileURLs([VFSPath])

        var paths: [VFSPath] {
            switch self {
            case let .items(_, paths), let .fileURLs(paths): paths
            }
        }
    }

    private struct Payload: Codable {
        var provider: String
        var path: String
    }

    /// One pasteboard item for a file (also used as a drag item).
    static func item(for file: FileItem, provider: ProviderID, fileURL: URL?) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        if let fileURL {
            item.setString(fileURL.absoluteString, forType: .fileURL)
        }
        if let data = try? JSONEncoder().encode(Payload(provider: provider.rawValue, path: file.path.string)) {
            item.setData(data, forType: itemType)
        }
        return item
    }

    static func write(
        _ items: [FileItem],
        provider: ProviderID,
        fileURL: (FileItem) -> URL?,
        to pasteboard: NSPasteboard
    ) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { item(for: $0, provider: provider, fileURL: fileURL($0)) })
    }

    static func read(from pasteboard: NSPasteboard) -> Content? {
        let entries = pasteboard.pasteboardItems ?? []
        let payloads = entries.compactMap { entry in
            entry.data(forType: itemType).flatMap { try? JSONDecoder().decode(Payload.self, from: $0) }
        }
        // Our own items, all from one provider: keep the provider (it may not be the local disk).
        if !payloads.isEmpty, payloads.count == entries.count, Set(payloads.map(\.provider)).count == 1 {
            let paths = payloads.compactMap { try? VFSPath($0.path) }
            return .items(provider: ProviderID(payloads[0].provider), paths: paths)
        }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        let paths = (urls ?? []).compactMap { try? VFSPath($0.path) }
        return paths.isEmpty ? nil : .fileURLs(paths)
    }
}

/// Whether a drop is accepted, and as a copy or a move.
enum DropDecision: Equatable {
    case copy
    case move

    /// Finder's rules, simplified: ⌥ forces a copy and ⌘ a move (the source offers only that
    /// operation then). Otherwise items from our own panes on the same provider move, and
    /// everything else (another provider, files from other apps) is copied, which never loses data.
    /// Dropping items onto themselves or into the folder they're already in is refused.
    static func make(
        _ content: FilePasteboard.Content,
        into folder: VFSPath,
        provider: ProviderID,
        allowed mask: NSDragOperation
    ) -> DropDecision? {
        let sameProvider = if case let .items(source, _) = content {
            source == provider
        } else {
            false
        }
        let paths = content.paths
        if sameProvider || content.isFileURLs,
           // Same file system: a folder can't go into itself, and items already here have nowhere to go.
           paths.contains(where: { folder.hasPrefix($0) }) || paths.allSatisfy({ $0.parent == folder })
        {
            return nil
        }
        let canCopy = mask.contains(.copy)
        let canMove = mask.contains(.move) || mask.contains(.generic)
        switch (canCopy, canMove) {
        case (true, true): return sameProvider ? .move : .copy
        case (true, false): return .copy
        case (false, true): return .move
        case (false, false): return nil
        }
    }
}

private extension FilePasteboard.Content {
    var isFileURLs: Bool {
        if case .fileURLs = self {
            return true
        }
        return false
    }
}
