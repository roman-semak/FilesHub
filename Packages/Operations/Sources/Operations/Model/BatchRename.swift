import Core
import Foundation
import VFS

/// Many renames in place, run as one operation and undone as one step (M5 batch rename).
///
/// Items keep their folder; only the last path component changes. The engine orders the renames
/// so that a name is freed before another item takes it (`b → c` runs before `a → b`), and runs
/// swaps and longer cycles (`a → b`, `b → a`) in two phases through a hidden temporary name.
/// It never overwrites: a target taken by an item outside the batch is an item error.
public struct BatchRename: Sendable {
    /// One item and its new name.
    public struct Entry: Sendable, Equatable {
        /// The item as it is now.
        public var path: VFSPath
        /// The new last path component.
        public var newName: String

        /// Creates an entry.
        public init(path: VFSPath, newName: String) {
            self.path = path
            self.newName = newName
        }
    }

    /// The file system of all items.
    public var provider: any FileSystemProvider
    /// The renames, in the order the user sees them. Entries whose name doesn't change are ignored.
    public var entries: [Entry]

    /// Creates a batch.
    public init(provider: any FileSystemProvider, entries: [Entry]) {
        self.provider = provider
        self.entries = entries
    }

    /// The key two names collide on. APFS (by default), HFS+, SMB and Dropbox ignore case and
    /// Unicode normalization, so the engine and the preview compare names this way everywhere,
    /// even on file systems that don't: it can only make the check stricter, never lose data.
    public static func collisionKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}
