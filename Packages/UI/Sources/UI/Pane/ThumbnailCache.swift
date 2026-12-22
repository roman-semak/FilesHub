import AppKit
@preconcurrency import QuickLookThumbnailing

/// Previews of local files for the grid view, made by the system's thumbnail service and kept in memory.
///
/// A request is keyed by file and size, so scrolling back to a file shows its preview at once. Nothing is
/// written to disk here: the system keeps its own thumbnail cache.
@MainActor
final class ThumbnailCache {
    private let cache = NSCache<NSString, NSImage>()

    init(countLimit: Int = 600) {
        cache.countLimit = countLimit
    }

    /// The preview already made for `url` at `size`, if any.
    func cached(for url: URL, size: CGFloat) -> NSImage? {
        cache.object(forKey: Self.key(url, size))
    }

    /// Makes the preview, or `nil` when the system has none (the caller keeps the file's icon).
    func thumbnail(for url: URL, size: CGFloat, scale: CGFloat) async -> NSImage? {
        let key = Self.key(url, size)
        if let image = cache.object(forKey: key) {
            return image
        }
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: size, height: size), scale: scale, representationTypes: .thumbnail
        )
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        else { return nil }
        let image = representation.nsImage
        cache.setObject(image, forKey: key)
        return image
    }

    private static func key(_ url: URL, _ size: CGFloat) -> NSString {
        "\(url.path)@\(Int(size))" as NSString
    }
}
