/// The power-user features hosted in this package. Each one gets its own folder when implemented.
public enum Feature: String, CaseIterable, Sendable {
    /// Batch rename with patterns, counters, regex and a preview (M5).
    case batchRename
    /// Folder compare and sync with a dry-run preview (M5).
    case folderCompare
    /// Search by name and content (M5).
    case search
    /// Built-in viewer and text editor (M6).
    case preview
    /// Git status column (M6).
    case gitStatus
}
