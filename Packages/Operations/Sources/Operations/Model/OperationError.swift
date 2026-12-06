import Core
import Foundation
import VFS

/// Why an operation could not run or finish.
public enum OperationError: Error, Sendable, LocalizedError {
    /// A folder would be copied or moved into itself or one of its subfolders.
    case intoItself(VFSPath)
    /// Source and destination are the same item.
    case sameLocation(VFSPath)
    /// The name is empty, contains "/" or is "." / "..".
    case invalidName(String)
    /// Two items of a batch rename would end up with the same name in one folder.
    case duplicateName(String)
    /// A copy or move with a new target name got more than one item.
    case targetNameNeedsSingleItem
    /// The provider can't do what the operation needs (e.g. no Trash on a server).
    case unsupported(VFSError)
    /// A provider call failed. The underlying error is kept.
    case provider(VFSError)

    public var errorDescription: String? {
        switch self {
        case let .intoItself(path):
            String(localized: "“\(path.name)” can’t be copied or moved into itself.", bundle: .module)
        case let .sameLocation(path):
            String(localized: "“\(path.name)” is already in this folder.", bundle: .module)
        case let .invalidName(name):
            String(localized: "“\(name)” is not a valid name.", bundle: .module)
        case let .duplicateName(name):
            String(localized: "More than one item would be named “\(name)”.", bundle: .module)
        case .targetNameNeedsSingleItem:
            String(localized: "A new name can only be given to a single item.", bundle: .module)
        case let .unsupported(error), let .provider(error):
            error.errorDescription
        }
    }
}
