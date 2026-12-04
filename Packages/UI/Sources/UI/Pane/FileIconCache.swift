import AppKit
import Core
import UniformTypeIdentifiers

/// System icons by file type, cached per extension. They are generic (not per file), so they work
/// for every provider, including remote ones.
@MainActor
final class FileIconCache {
    private var cache: [String: NSImage] = [:]

    func icon(for item: FileItem) -> NSImage {
        let key: String
        let type: UTType
        switch item.kind {
        case .directory:
            key = "/folder"
            type = .folder
        case .symlink:
            key = "/symlink"
            type = .symbolicLink
        case .other:
            key = "/item"
            type = .item
        case .file:
            let ext = (item.name as NSString).pathExtension.lowercased()
            key = ext
            type = UTType(filenameExtension: ext) ?? .data
        }
        if let cached = cache[key] {
            return cached
        }
        let image = NSWorkspace.shared.icon(for: type)
        image.size = NSSize(width: 16, height: 16)
        cache[key] = image
        return image
    }
}
