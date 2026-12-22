import Foundation

/// How a pane draws its folder.
public enum PaneViewMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Rows with columns (name, size, date): the table.
    case list
    /// Small icons with the name under each.
    case icons
    /// Large previews with the name under each.
    case grid

    public var id: String {
        rawValue
    }

    /// The size range of the mode: a font scale for the list, points for an icon or a preview.
    var zoomRange: ClosedRange<Double> {
        switch self {
        case .list: 0.8 ... 1.8
        case .icons: 32 ... 128
        case .grid: 64 ... 256
        }
    }

    /// The size a mode starts with and ⌘0 returns to.
    var defaultZoom: Double {
        switch self {
        case .list: 1
        case .icons: 64
        case .grid: 128
        }
    }

    /// How much one zoom step changes the size.
    var zoomStep: Double {
        switch self {
        case .list: 0.1
        case .icons: 16
        case .grid: 32
        }
    }

    /// Whether the mode shows items as tiles (the collection view) and not as table rows.
    var usesTiles: Bool {
        self != .list
    }

    /// SF Symbol of the mode's button.
    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .icons: "square.grid.3x3"
        case .grid: "square.grid.2x2"
        }
    }

    /// The mode's name, as the menu and the status bar picker say it.
    var title: String {
        switch self {
        case .list: String(localized: "as List", bundle: .module)
        case .icons: String(localized: "as Icons", bundle: .module)
        case .grid: String(localized: "as Grid", bundle: .module)
        }
    }
}

/// A pane's view mode and the size chosen in each mode. Plain values, so it is saved as JSON and copied
/// to a new tab.
public struct PaneViewSettings: Codable, Equatable, Sendable {
    public var mode: PaneViewMode
    private var sizes: [PaneViewMode: Double]

    /// List mode at its default size.
    public init(mode: PaneViewMode = .list, sizes: [PaneViewMode: Double] = [:]) {
        self.mode = mode
        self.sizes = sizes
    }

    /// The size in the current mode, within the mode's range.
    public var zoom: Double {
        get { size(in: mode) }
        set { sizes[mode] = min(max(newValue, mode.zoomRange.lowerBound), mode.zoomRange.upperBound) }
    }

    /// The size remembered for `mode`.
    public func size(in mode: PaneViewMode) -> Double {
        min(max(sizes[mode] ?? mode.defaultZoom, mode.zoomRange.lowerBound), mode.zoomRange.upperBound)
    }

    /// One step bigger (`+1`) or smaller (`-1`) in the current mode.
    mutating func step(_ direction: Double) {
        zoom += direction * mode.zoomStep
    }

    /// Back to the current mode's default size.
    mutating func resetZoom() {
        zoom = mode.defaultZoom
    }

    /// Whether the size can still grow / shrink (the menu greys the command at the limit).
    var canZoomIn: Bool {
        zoom < mode.zoomRange.upperBound - 0.0001
    }

    var canZoomOut: Bool {
        zoom > mode.zoomRange.lowerBound + 0.0001
    }

    // MARK: Saving

    private static let defaultsKey = "pane.viewSettings"

    /// The settings saved by the last session, or the defaults.
    public static func load(from defaults: UserDefaults = .standard) -> PaneViewSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(PaneViewSettings.self, from: data)
        else { return PaneViewSettings() }
        return settings
    }

    /// Remembers the settings for the next session (and for panes opened later).
    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}
