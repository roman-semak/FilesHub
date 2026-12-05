import AppKit
import Core
import Foundation

/// Reads and writes files on a pasteboard (⌘C / ⌘V now, drag and drop later).
///
/// Two representations are written side by side:
/// - file URLs, so Finder and other apps understand local files;
/// - a private type with the provider id and paths, so items of any provider (SFTP, S3…) can be
///   pasted between our own panes.
enum FilePasteboard {
    static let itemsType = NSPasteboard.PasteboardType("app.dualpane.items")

    /// What a pasteboard holds.
    enum Content: Equatable {
        /// Items copied from one of our panes.
        case items(provider: ProviderID, paths: [VFSPath])
        /// Local files from Finder or another app.
        case fileURLs([VFSPath])
    }

    private struct Payload: Codable {
        var provider: String
        var paths: [String]
    }

    static func write(
        _ items: [FileItem],
        provider: ProviderID,
        fileURL: (FileItem) -> URL?,
        to pasteboard: NSPasteboard
    ) {
        pasteboard.clearContents()
        let urls = items.compactMap(fileURL) as [NSURL]
        if !urls.isEmpty {
            pasteboard.writeObjects(urls)
        }
        let payload = Payload(provider: provider.rawValue, paths: items.map(\.path.string))
        if let data = try? JSONEncoder().encode(payload) {
            if urls.isEmpty {
                pasteboard.declareTypes([itemsType], owner: nil)
            } else {
                pasteboard.addTypes([itemsType], owner: nil)
            }
            pasteboard.setData(data, forType: itemsType)
        }
    }

    static func read(from pasteboard: NSPasteboard) -> Content? {
        if let data = pasteboard.data(forType: itemsType),
           let payload = try? JSONDecoder().decode(Payload.self, from: data)
        {
            let paths = payload.paths.compactMap { try? VFSPath($0) }
            if !paths.isEmpty {
                return .items(provider: ProviderID(payload.provider), paths: paths)
            }
        }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        let paths = (urls ?? []).compactMap { try? VFSPath($0.path) }
        return paths.isEmpty ? nil : .fileURLs(paths)
    }
}
