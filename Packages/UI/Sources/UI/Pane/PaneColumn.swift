import AppKit

/// Columns of a file pane.
enum PaneColumn: String, CaseIterable {
    case name
    /// Git status letter; hidden unless the folder is in a local Git repository.
    case git
    case size
    case modified

    var identifier: NSUserInterfaceItemIdentifier {
        NSUserInterfaceItemIdentifier(rawValue)
    }

    /// `nil` for columns that can't be sorted by.
    var sortKey: SortKey? {
        switch self {
        case .name: .name
        case .git: nil
        case .size: .size
        case .modified: .modified
        }
    }

    var title: String {
        switch self {
        case .name: String(localized: "Name", bundle: .module)
        case .git: String(localized: "Git", bundle: .module)
        case .size: String(localized: "Size", bundle: .module)
        case .modified: String(localized: "Modified", bundle: .module)
        }
    }

    var initialWidth: CGFloat {
        switch self {
        case .name: 280
        case .git: 30
        case .size: 80
        case .modified: 160
        }
    }

    var minWidth: CGFloat {
        switch self {
        case .name: 120
        case .git: 24
        case .size: 60
        case .modified: 110
        }
    }

    var alignment: NSTextAlignment {
        switch self {
        case .size: .right
        case .git: .center
        default: .left
        }
    }
}
