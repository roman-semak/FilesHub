import Core
import SwiftUI

/// A place in the sidebar: a folder the active pane can jump to.
public struct SidebarItem: Identifiable, Hashable, Sendable {
    /// The folder to open.
    public let path: VFSPath
    /// Label shown in the sidebar and the Go menu.
    public let title: String
    /// SF Symbol name.
    public let systemImage: String
    /// Optional Go-menu shortcut (Finder's, e.g. ⇧⌘H for Home).
    public let shortcut: Shortcut?

    /// A menu shortcut. Kept as plain values so the item stays `Sendable`.
    public struct Shortcut: Hashable, Sendable {
        /// The key, e.g. "h".
        public let key: Character
        /// `EventModifiers` isn't Hashable, so its raw value is stored instead.
        private let modifierBits: Int

        /// Modifier keys.
        public var modifiers: EventModifiers {
            EventModifiers(rawValue: modifierBits)
        }

        /// Creates a shortcut.
        public init(_ key: Character, modifiers: EventModifiers) {
            self.key = key
            modifierBits = modifiers.rawValue
        }
    }

    public var id: VFSPath {
        path
    }

    /// Creates an item.
    public init(path: VFSPath, title: String, systemImage: String, shortcut: Shortcut? = nil) {
        self.path = path
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
    }
}
