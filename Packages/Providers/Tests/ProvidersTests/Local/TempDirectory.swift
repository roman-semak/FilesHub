import Core
import Foundation

/// A unique, disposable directory under the system temp folder. Tests never touch real user folders.
struct TempDirectory {
    let url: URL
    let path: VFSPath

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DualPaneTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        path = try VFSPath(url.path)
    }

    /// Removes the directory, first restoring permissions that a test may have revoked.
    func remove() {
        if let enumerator = FileManager.default.enumerator(atPath: url.path) {
            for case let relative as String in enumerator {
                chmod(url.appendingPathComponent(relative).path, 0o755)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }
}
