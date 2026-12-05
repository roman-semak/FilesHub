import Core
import Foundation
import VFS

extension LocalProvider: TrashingProvider {
    /// Moves the item to the Trash of its volume, exactly like Finder's "Move to Trash".
    public func trash(_ path: VFSPath) async throws -> VFSPath? {
        var info = Darwin.stat()
        guard lstat(path.string, &info) == 0 else { throw VFSError.lastPOSIX(path: path) }
        // `trashItem` reports the final location through an Objective-C out-parameter
        // (`NSURL **`), which Swift exposes as a pointer to an optional.
        var resulting: NSURL?
        do {
            try FileManager().trashItem(at: URL(fileURLWithPath: path.string), resultingItemURL: &resulting)
        } catch {
            throw VFSError.fileManager(error, path: path)
        }
        return resulting?.path.flatMap { try? VFSPath($0) }
    }
}
