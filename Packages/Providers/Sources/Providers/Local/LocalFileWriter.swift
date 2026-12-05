import Core
import Foundation
import VFS

/// Writes to a hidden temp file next to the destination and publishes it with an atomic rename.
///
/// - The temp file is named `.<name>.<random>.dpart`. The random part lets two writers target the
///   same name without clobbering each other, and leaves stale temps from a crash identifiable.
/// - `commit()` calls `fsync`, then `renamex_np`. Without `overwrite` it passes `RENAME_EXCL`, so the
///   kernel refuses to replace a file that appeared in the meantime.
/// - If the writer is dropped without `commit()`/`abort()`, `deinit` removes the temp file.
///
/// It is an `actor` so `write`, `commit` and `abort` never run concurrently on the same file descriptor.
actor LocalFileWriter: FileWriter {
    private let destination: VFSPath
    private let tempPath: String
    private let options: WriteOptions
    private var fd: Int32
    private var isClosed = false

    init(destination: VFSPath, options: WriteOptions) throws {
        guard let parent = destination.parent else { throw VFSError.alreadyExists(destination) }

        // Fail early if the destination exists. `commit()` re-checks atomically anyway.
        var info = Darwin.stat()
        if lstat(destination.string, &info) == 0 {
            if info.st_mode & S_IFMT == S_IFDIR {
                throw VFSError.isADirectory(destination)
            }
            if !options.overwrite {
                throw VFSError.alreadyExists(destination)
            }
        }

        tempPath = Self.temporaryPath(for: destination, in: parent)
        fd = open(tempPath, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            throw errno == ENOENT ? VFSError.notFound(parent) : VFSError.lastPOSIX(path: parent)
        }
        self.destination = destination
        self.options = options
    }

    deinit {
        // Safety net for a writer that was never committed or aborted: leave nothing behind.
        if fd >= 0 {
            close(fd)
        }
        if !isClosed {
            unlink(tempPath)
        }
    }

    func write(_ data: Data) throws {
        guard !isClosed else { throw VFSError.writerClosed }
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, raw.baseAddress?.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    throw VFSError.lastPOSIX(path: destination)
                }
                offset += written
            }
        }
    }

    func commit() throws {
        guard !isClosed else { throw VFSError.writerClosed }
        isClosed = true
        defer { closeDescriptor() }
        do {
            if let modified = options.modified {
                try setModificationDate(modified)
            }
            guard fsync(fd) == 0 else { throw VFSError.lastPOSIX(path: destination) }
            let flags = options.overwrite ? 0 : UInt32(RENAME_EXCL)
            guard renamex_np(tempPath, destination.string, flags) == 0 else {
                throw errno == ENOENT
                    ? VFSError.notFound(destination.parent ?? destination)
                    : VFSError.lastPOSIX(path: destination)
            }
        } catch {
            unlink(tempPath)
            throw error
        }
    }

    func abort() {
        guard !isClosed else { return }
        isClosed = true
        closeDescriptor()
        unlink(tempPath)
    }

    private func closeDescriptor() {
        if fd >= 0 {
            close(fd)
            fd = -1
        }
    }

    private func setModificationDate(_ date: Date) throws {
        let seconds = date.timeIntervalSince1970.rounded(.down)
        let mtime = timespec(tv_sec: Int(seconds), tv_nsec: Int((date.timeIntervalSince1970 - seconds) * 1e9))
        var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), mtime]
        guard futimens(fd, &times) == 0 else { throw VFSError.lastPOSIX(path: destination) }
    }

    /// `.<name>.<random>.dpart` next to the destination. Shared with `LocalProvider.copy`.
    static func temporaryPath(for destination: VFSPath, in parent: VFSPath) -> String {
        let tempName = ".\(truncated(destination.name)).\(UUID().uuidString.prefix(8)).dpart"
        return parent.string == "/" ? "/\(tempName)" : "\(parent.string)/\(tempName)"
    }

    /// Keeps the temp name under NAME_MAX (255 bytes) even for very long destination names.
    private static func truncated(_ name: String) -> String {
        var result = Substring(name)
        while result.utf8.count > 200 {
            result = result.dropLast()
        }
        return String(result)
    }
}
