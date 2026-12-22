import AppKit
import Core

/// How tiles look: the theme, the tile size and what each tile shows.
extension PaneIconView.Coordinator {
    func applyTheme(to scrollView: NSScrollView) {
        scrollView.appearance = theme.appearance
        scrollView.backgroundColor = theme.customStripe == nil ? .controlBackgroundColor : theme.color(.background)
        collectionView?.backgroundColors = [scrollView.backgroundColor]
    }

    /// Tile size from the mode and the chosen icon size: the name needs room for two lines.
    func applyLayout() {
        guard let layout = collectionView?.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        let width = max(size + 28, 76)
        layout.itemSize = NSSize(width: width, height: size + 16 + labelHeight)
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 6
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        layout.invalidateLayout()
    }

    var labelFont: NSFont {
        theme.font
    }

    var labelHeight: CGFloat {
        ceil((labelFont.ascender - labelFont.descender + labelFont.leading) * 2) + 4
    }

    func refreshVisibleItems() {
        guard let collectionView else { return }
        for case let item as PaneIconItem in collectionView.visibleItems() {
            if let index = collectionView.indexPath(for: item)?.item, rows.indices.contains(index) {
                configure(item, with: rows[index])
            }
        }
    }

    func configure(_ item: PaneIconItem, with file: FileItem) {
        let color = file.isHidden ? theme.color(.hiddenText) : theme.color(.text)
        item.representedPath = file.path.string
        item.configure(
            name: file.name, image: icons.icon(for: file), imageSize: CGFloat(size),
            font: labelFont, color: color
        )
        guard mode == .grid, file.kind == .file || file.kind == .directory,
              let url = actions.previewURL(file)
        else { return }
        let points = CGFloat(size)
        let scale = collectionView?.window?.backingScaleFactor ?? 2
        if let cached = thumbnails.cached(for: url, size: points) {
            item.setImage(cached)
            return
        }
        let path = file.path.string
        Task { @MainActor [weak item, thumbnails] in
            guard let image = await thumbnails.thumbnail(for: url, size: points, scale: scale),
                  let item, item.representedPath == path
            else { return }
            item.setImage(image)
        }
    }
}
