import Foundation

/// The color slots of a pane theme. The raw value is the key in a theme file's `colors` object.
public enum ThemeColorRole: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    /// The table background.
    case background
    /// Every other row's background (stripes).
    case rowStripe
    /// File names.
    case text
    /// Size, date and other secondary columns.
    case secondaryText
    /// Names of hidden items (dot files).
    case hiddenText
    /// Background of marked (selected) rows.
    case selection
    /// Background of the cursor row.
    case cursorRow
    /// Text of marked rows.
    case markedText
    /// Git: modified.
    case gitModified
    /// Git: added.
    case gitAdded
    /// Git: deleted.
    case gitDeleted
    /// Git: renamed.
    case gitRenamed
    /// Git: untracked.
    case gitUntracked
    /// Git: conflicted.
    case gitConflicted
    /// Git: ignored.
    case gitIgnored

    public var id: String {
        rawValue
    }

    /// Whether the slot colors text (checked for contrast) rather than a background.
    public var isForeground: Bool {
        switch self {
        case .background, .rowStripe, .selection, .cursorRow: false
        default: true
        }
    }

    /// The background this text color is drawn on, for the contrast check.
    public var contrastBackground: ThemeColorRole {
        self == .markedText ? .selection : .background
    }

    /// The name shown in Settings.
    public var title: String {
        switch self {
        case .background: String(localized: "Background", bundle: .module)
        case .rowStripe: String(localized: "Row stripes", bundle: .module)
        case .text: String(localized: "Text", bundle: .module)
        case .secondaryText: String(localized: "Secondary text", bundle: .module)
        case .hiddenText: String(localized: "Hidden items", bundle: .module)
        case .selection: String(localized: "Selection", bundle: .module)
        case .cursorRow: String(localized: "Cursor row", bundle: .module)
        case .markedText: String(localized: "Marked items", bundle: .module)
        default: gitTitle
        }
    }

    private var gitTitle: String {
        switch self {
        case .gitModified: String(localized: "Git: modified", bundle: .module)
        case .gitAdded: String(localized: "Git: added", bundle: .module)
        case .gitDeleted: String(localized: "Git: deleted", bundle: .module)
        case .gitRenamed: String(localized: "Git: renamed", bundle: .module)
        case .gitUntracked: String(localized: "Git: untracked", bundle: .module)
        case .gitConflicted: String(localized: "Git: conflicted", bundle: .module)
        default: String(localized: "Git: ignored", bundle: .module)
        }
    }
}
