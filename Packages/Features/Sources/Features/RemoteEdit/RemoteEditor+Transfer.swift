import Core
import Foundation
import VFS

extension RemoteEditor {
    /// Uploads the local copy. With `checkingServer`, a server version newer than the one the copy
    /// is based on stops the upload and puts the session in conflict.
    func upload(_ id: UUID, checkingServer: Bool) async {
        guard let entry = entries[id] else { return }
        entries[id]?.isUploading = true
        setState(.uploading, of: id)
        let session = entry.session
        do {
            if checkingServer, let server = try await serverItem(session.remotePath, on: entry.remote),
               Stamp(server) != entry.remoteStamp
            {
                finishUpload(id, state: .conflict(serverModified: server.modified))
                return
            }
            // Stamp taken before reading: a save during the upload makes the next check upload again.
            let uploaded = try await local.stat(session.localPath)
            try await Self.copy(
                session.localPath, from: local, to: session.remotePath, on: entry.remote, modified: nil, overwrite: true
            )
            let server = try await entry.remote.stat(session.remotePath)
            entries[id]?.remoteStamp = Stamp(server)
            entries[id]?.localStamp = Stamp(uploaded)
            finishUpload(id, state: .synced(lastUpload: .now))
        } catch {
            finishUpload(id, state: .failed(error.localizedDescription))
        }
        if entries[id]?.checkAgain == true {
            entries[id]?.checkAgain = false
            await uploadIfChanged(id)
        }
    }

    /// Replaces the local copy with the server's current version.
    func downloadServerVersion(_ id: UUID) async {
        guard let entry = entries[id] else { return }
        let session = entry.session
        do {
            let server = try await entry.remote.stat(session.remotePath)
            try await Self.copy(
                session.remotePath, from: entry.remote, to: session.localPath, on: local,
                modified: server.modified, overwrite: true
            )
            entries[id]?.remoteStamp = Stamp(server)
            entries[id]?.localStamp = try await Stamp(local.stat(session.localPath))
            setState(.synced(lastUpload: nil), of: id)
        } catch {
            setState(.failed(error.localizedDescription), of: id)
        }
    }

    private func finishUpload(_ id: UUID, state: RemoteEditSession.State) {
        entries[id]?.isUploading = false
        setState(state, of: id)
    }

    /// The server's file, or `nil` if it was deleted (then the upload recreates it).
    private func serverItem(_ path: VFSPath, on remote: any FileSystemProvider) async throws -> FileItem? {
        do {
            return try await remote.stat(path)
        } catch VFSError.notFound {
            return nil
        }
    }

    /// Streams a file from one provider to another. The writer only replaces the destination
    /// once everything arrived (`.dpart` + rename), so a failed copy leaves the old file intact.
    static func copy(
        _ source: VFSPath,
        from: any FileSystemProvider,
        to destination: VFSPath,
        on target: any FileSystemProvider,
        modified: Date?,
        overwrite: Bool = false
    ) async throws {
        let writer = try await target.write(
            destination,
            options: WriteOptions(overwrite: overwrite, modified: modified)
        )
        do {
            for try await chunk in from.read(source, range: nil) {
                try await writer.write(chunk)
            }
            // A cancelled stream just ends; don't publish what may be a truncated file.
            try Task.checkCancellation()
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
    }
}
