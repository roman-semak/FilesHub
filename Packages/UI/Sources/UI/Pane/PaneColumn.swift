import AppKit

/// Columns of a file pane.
enum PaneColumn: String, CaseIterable {
    case name
    case size
    case modified

    var identifier: NSUserInterfaceItemIdentifier {
        NSUserInterfaceItemIdentifier(rawValue)
    }

    var sortKey: SortKey {
        switch self {
        case .name: .name
        case .size: .size
        case .modified: .modified
        }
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
        case .modified: 160
        }
    }

    var minWidth: CGFloat {
        switch self {
        case .name: 120
        case .size: 60
        case .modified: 110
        }
    }

    var alignment: NSTextAlignment {
        self == .size ? .right : .left
    }
}
