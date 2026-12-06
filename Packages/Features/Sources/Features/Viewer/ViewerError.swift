import Foundation

/// Errors of the built-in viewer and editor.
public enum ViewerError: Error, Sendable, LocalizedError, Equatable {
    /// The file is too big to load whole, so it can't be edited (it can still be viewed, paged).
    case tooLargeToEdit(name: String, limit: Int64)
    /// The file is a folder or another non-file entry.
    case notAFile(name: String)
    /// The file doesn't look like text (it can still be viewed as hex).
    case binaryFile(name: String)
    /// The bytes aren't valid in the chosen encoding.
    case cannotDecode(encoding: String)
    /// Some characters can't be written in the file's encoding.
    case cannotEncode(encoding: String)
    /// The file changed (or was deleted) since it was loaded: saving would overwrite someone else's change.
    case changedOnDisk(name: String)

    public var errorDescription: String? {
        switch self {
        case let .tooLargeToEdit(name, limit):
            let size = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            return String(localized: "“\(name)” is larger than \(size) and can only be viewed.", bundle: .module)
        case let .notAFile(name):
            return String(localized: "“\(name)” is not a file.", bundle: .module)
        case let .binaryFile(name):
            return String(localized: "“\(name)” is not a text file.", bundle: .module)
        case let .cannotDecode(encoding):
            return String(localized: "The file can’t be read as \(encoding).", bundle: .module)
        case let .cannotEncode(encoding):
            return String(localized: "Some characters can’t be saved as \(encoding).", bundle: .module)
        case let .changedOnDisk(name):
            return String(localized: "“\(name)” was changed by another app since you opened it.", bundle: .module)
        }
    }
}
