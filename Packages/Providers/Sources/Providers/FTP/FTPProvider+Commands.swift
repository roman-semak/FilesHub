import Core
import Foundation
import VFS

/// Single-command helpers shared by ``FTPProvider`` and ``FTPFileWriter``.
extension FTPProvider {
    /// Plain `RNFR`/`RNTO`. Whether it replaces an existing target depends on the server.
    func rename(_ from: VFSPath, _ to: VFSPath) async throws {
        _ = try await request(from) { try await $0.commands($1, ["RNFR \(from.string)", "RNTO \(to.string)"]) }
    }

    /// Deletes a file; errors are ignored when `quietly` (cleanup of temp files).
    func deleteFile(_ path: VFSPath, quietly: Bool = false) async throws {
        do {
            _ = try await request(path) { try await $0.commands($1, ["DELE \(path.string)"]) }
        } catch {
            if !quietly {
                throw error
            }
        }
    }

    /// Sets the modification time with `MFMT` if the server supports it (failure is ignored: `*`).
    func setModified(_ date: Date, of path: VFSPath) async {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        _ = try? await request(path) { try await $0.commands(
            $1,
            ["*MFMT \(formatter.string(from: date)) \(path.string)"]
        ) }
    }

    static func vfs(_ error: any Error, _ path: VFSPath) -> VFSError {
        switch error {
        case let error as VFSError: error
        case let failure as FTPFailure: failure.vfsError(path: path)
        case let error as RemoteError: .underlying(path: path, error: error)
        case is CancellationError: .cancelled
        default: .underlying(path: path, error: RemoteError.protocolError(String(describing: type(of: error))))
        }
    }
}
