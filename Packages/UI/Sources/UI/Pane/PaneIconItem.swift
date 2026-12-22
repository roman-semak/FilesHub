import AppKit

/// One tile of the icons and grid views: the icon (or preview) with the name under it.
///
/// Frames are set by hand in `layout()`: a tile is created for every visible item while scrolling, and
/// manual layout is cheaper than constraints.
final class PaneIconItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("PaneIconItem")

    /// The file this tile shows now. A preview that arrives late is dropped if the tile was reused.
    var representedPath: String?
    private var tile: PaneIconItemView? {
        view as? PaneIconItemView
    }

    override func loadView() {
        view = PaneIconItemView()
    }

    override var isSelected: Bool {
        didSet { tile?.isSelected = isSelected }
    }

    func configure(name: String, image: NSImage, imageSize: CGFloat, font: NSFont, color: NSColor) {
        tile?.configure(name: name, image: image, imageSize: imageSize, font: font, color: color)
    }

    func setImage(_ image: NSImage) {
        tile?.imageView.image = image
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        representedPath = nil
        tile?.imageView.image = nil
    }
}

/// The tile's view: a rounded highlight when selected, the image on top and up to two lines of name below.
final class PaneIconItemView: NSView {
    let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var imageSize: CGFloat = 64
    private let padding: CGFloat = 4

    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            needsDisplay = true
            updateLabelColor()
        }
    }

    private var labelColor = NSColor.labelColor

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 2
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        addSubview(imageView)
        addSubview(label)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("PaneIconItemView is made in code")
    }

    func configure(name: String, image: NSImage, imageSize: CGFloat, font: NSFont, color: NSColor) {
        self.imageSize = imageSize
        label.stringValue = name
        label.font = font
        labelColor = color
        imageView.image = image
        setAccessibilityLabel(name)
        updateLabelColor()
        needsLayout = true
    }

    private func updateLabelColor() {
        label.textColor = isSelected ? .alternateSelectedControlTextColor : labelColor
    }

    override func layout() {
        super.layout()
        let width = bounds.width - padding * 2
        // AppKit's y axis points up: the image sits at the top, the name below it.
        let imageFrame = NSRect(
            x: padding + (width - imageSize) / 2, y: bounds.height - padding - imageSize,
            width: imageSize, height: imageSize
        )
        imageView.frame = imageFrame
        let labelHeight = max(imageFrame.minY - padding * 2, 0)
        let fitted = label.sizeThatFits(NSSize(width: width, height: labelHeight))
        label.frame = NSRect(
            x: padding, y: imageFrame.minY - padding - min(fitted.height, labelHeight),
            width: width, height: min(fitted.height, labelHeight)
        )
    }

    override func draw(_: NSRect) {
        guard isSelected else { return }
        // The label gets the accent color behind it; the picture keeps a soft highlight, like Finder.
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: imageView.frame.insetBy(dx: -3, dy: -3), xRadius: 6, yRadius: 6).fill()
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: label.frame.insetBy(dx: -3, dy: -1), xRadius: 4, yRadius: 4).fill()
    }
}
