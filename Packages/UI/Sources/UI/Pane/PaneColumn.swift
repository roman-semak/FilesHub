import AppKit

/// Columns of a file pane.
enum PaneColumn: String, CaseIterable {
    case name
    case size
    case modified

    var identifier: NSUserInterfaceItemIdentifier {
        NSUserInterfaceItemIdentifier(rawValue)
    }

    var title: String {
        switch self {
        case .name: String(localized: "Name", bundle: .module)
        case .size: String(localized: "Size", bundle: .module)
        case .modified: String(localized: "Modified", bundle: .module)
        }
    }

    var initialWidth: CGFloat {
        switch self {
        case .name: 280
        case .size: 80
        case .modified: 150
        }
    }
}
