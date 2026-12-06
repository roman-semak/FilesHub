import AppKit
import Features

/// User-facing names for compare and sync values.
enum CompareLabels {
    static func title(_ status: CompareStatus) -> String {
        switch status {
        case .same: String(localized: "Same", bundle: .module)
        case .leftOnly: String(localized: "Left only", bundle: .module)
        case .rightOnly: String(localized: "Right only", bundle: .module)
        case .leftNewer: String(localized: "Newer on left", bundle: .module)
        case .rightNewer: String(localized: "Newer on right", bundle: .module)
        case .differs: String(localized: "Different", bundle: .module)
        case .typeMismatch: String(localized: "File vs. folder", bundle: .module)
        case let .error(message): String(localized: "Error: \(message)", bundle: .module)
        }
    }

    static func color(_ status: CompareStatus) -> NSColor {
        switch status {
        case .same: .secondaryLabelColor
        case .leftOnly, .leftNewer: .systemBlue
        case .rightOnly, .rightNewer: .systemGreen
        case .differs, .typeMismatch: .systemOrange
        case .error: .systemRed
        }
    }

    static func title(_ mode: CompareMode) -> String {
        switch mode {
        case .sizeAndDate: String(localized: "Size and date", bundle: .module)
        case .content: String(localized: "Content", bundle: .module)
        case .nameOnly: String(localized: "Name only", bundle: .module)
        }
    }

    static func title(_ mode: SyncMode) -> String {
        switch mode {
        case .update: String(localized: "Update", bundle: .module)
        case .mirror: String(localized: "Mirror", bundle: .module)
        case .twoWay: String(localized: "Two-way", bundle: .module)
        }
    }

    static func title(_ direction: SyncDirection) -> String {
        switch direction {
        case .leftToRight: String(localized: "Left → Right", bundle: .module)
        case .rightToLeft: String(localized: "Right → Left", bundle: .module)
        }
    }

    static func help(_ mode: SyncMode) -> String {
        switch mode {
        case .update:
            String(localized: "Copies new and newer files. Nothing is deleted.", bundle: .module)
        case .mirror:
            String(
                localized: "Makes the destination an exact copy. Extra items go to the Trash.",
                bundle: .module
            )
        case .twoWay:
            String(
                localized: "Copies new and newer files both ways. Nothing is deleted; conflicts are listed.",
                bundle: .module
            )
        }
    }

    static func title(_ action: SyncAction) -> String {
        let arrow = action.side == .left ? "→" : "←"
        let onLeft = action.side == .left
        switch action.kind {
        case .copy:
            return String(localized: "\(arrow) Copy", bundle: .module)
        case .replace(destinationIsNewer: false):
            return String(localized: "\(arrow) Replace", bundle: .module)
        case .replace(destinationIsNewer: true):
            return String(localized: "\(arrow) Replace newer", bundle: .module)
        case .trash:
            if onLeft {
                return String(localized: "Trash on left", bundle: .module)
            }
            return String(localized: "Trash on right", bundle: .module)
        case .deletePermanently:
            if onLeft {
                return String(localized: "Delete on left permanently", bundle: .module)
            }
            return String(localized: "Delete on right permanently", bundle: .module)
        }
    }

    static func title(_ reason: SyncConflict.Reason) -> String {
        switch reason {
        case .bothChanged: String(localized: "Conflict: changed on both sides", bundle: .module)
        case .typeMismatch: String(localized: "Conflict: file vs. folder", bundle: .module)
        case let .error(message): String(localized: "Not compared: \(message)", bundle: .module)
        }
    }

    static func color(_ action: SyncAction) -> NSColor {
        switch action.kind {
        case .copy: .labelColor
        case .replace(destinationIsNewer: false): .systemBlue
        case .replace(destinationIsNewer: true), .trash: .systemOrange
        case .deletePermanently: .systemRed
        }
    }
}
