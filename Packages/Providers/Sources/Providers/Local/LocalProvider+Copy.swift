import Core
import Foundation
import VFS

extension LocalProvider: NativeCopyingProvider {
    /// Copies with `copyfile(3)`: data, extended attributes, ACLs, resource forks and dates
    /// (`COPYFILE_ALL`), cloned instantly on APFS when possible (`COPYFILE_CLONE`). The copy goes to
    /// `.<name>.<random>.dpart`, is flushed with `fsync`, and only then gets its real name through an
    /// atomic rename. A symlink is copied as a link, never followed.
    public func copy(
        _ from: VFSPath,
        to: VFSPath,
        options: WriteOptions,
        progress: @Sendable (Int64) -> Void
    ) async throws {
        let size = try Self.checkCopy(from, to: to, overwrite: options.overwrite)
        guard let parent = to.parent else { throw VFSError.alreadyExists(to) }
        let temp = LocalFileWriter.temporaryPath(for: to, in: parent)
        do {
            try CopyFileRun.copy(from: from, toPath: temp, destination: to, progress: progress)
            progress(size)
            // Last chance to cancel: nothing is visible under the real name yet.
            try Task.checkCancellation()
            try Self.finish(temp: temp, destination: to, options: options)
        } catch {
            unlink(temp)
            throw error
        }
    }

    /// Validates source and destination. Returns the source size.
    private static func checkCopy(_ from: VFSPath, to: VFSPath, overwrite: Bool) throws -> Int64 {
        var source = Darwin.stat()
        guard lstat(from.string, &source) == 0 else { throw VFSError.lastPOSIX(path: from) }
        guard source.st_mode & S_IFMT != S_IFDIR else { throw VFSError.isADirectory(from) }
        var target = Darwin.stat()
        if lstat(to.string, &target) == 0 {
            guard target.st_mode & S_IFMT != S_IFDIR else { throw VFSError.isADirectory(to) }
            guard overwrite else { throw VFSError.alreadyExists(to) }
        }
        return Int64(source.st_size)
    }

    /// Applies the requested date, flushes the temp file to disk and renames it into place.
    private static func finish(temp: String, destination: VFSPath, options: WriteOptions) throws {
        if let modified = options.modified {
            let seconds = modified.timeIntervalSince1970.rounded(.down)
            let mtime = timespec(
                tv_sec: Int(seconds),
                tv_nsec: Int((modified.timeIntervalSince1970 - seconds) * 1e9)
            )
            var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), mtime]
            guard utimensat(AT_FDCWD, temp, &times, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw VFSError.lastPOSIX(path: destination)
            }
        }
        // A move deletes the source right after this copy, so the data must really be on disk.
        let fd = open(temp, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd >= 0 {
            defer { close(fd) }
            guard fsync(fd) == 0 else { throw VFSError.lastPOSIX(path: destination) }
        }
        let flags = options.overwrite ? 0 : UInt32(RENAME_EXCL)
        guard renamex_np(temp, destination.string, flags) == 0 else {
            throw VFSError.lastPOSIX(path: destination)
        }
    }
}

/// One `copyfile` call with a progress callback.
///
/// `copyfile` is a C API: its status callback is a plain C function pointer that can't capture
/// Swift state. State travels through the `ctx` pointer instead, as an unretained reference to this
/// object, which stays alive because the whole copy runs synchronously inside `copy(...)`.
private final class CopyFileRun {
    let progress: (Int64) -> Void

    private init(progress: @escaping (Int64) -> Void) {
        self.progress = progress
    }

    static func copy(
        from: VFSPath,
        toPath: String,
        destination: VFSPath,
        progress: @Sendable (Int64) -> Void
    ) throws {
        guard let state = copyfile_state_alloc() else { throw VFSError.lastPOSIX(path: destination) }
        defer { copyfile_state_free(state) }
        // The closure is only used during this synchronous call, so it doesn't really escape.
        try withoutActuallyEscaping(progress) { progress in
            let run = CopyFileRun(progress: progress)
            try withExtendedLifetime(run) {
                let context = Unmanaged.passUnretained(run).toOpaque()
                copyfile_state_set(
                    state,
                    UInt32(COPYFILE_STATE_STATUS_CB),
                    unsafeBitCast(statusCallback, to: UnsafeRawPointer.self)
                )
                copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), context)
                let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL)
                guard copyfile(from.string, toPath, state, flags) == 0 else {
                    if errno == ECANCELED {
                        throw CancellationError()
                    }
                    throw errno == ENOENT ? VFSError.notFound(from) : VFSError.lastPOSIX(path: destination)
                }
            }
        }
    }

    /// Called by `copyfile` on the copying thread. Returning `COPYFILE_QUIT` stops the copy with
    /// `ECANCELED`. `Task.isCancelled` works here because the copy runs synchronously inside the task.
    private static let statusCallback: copyfile_callback_t = { what, stage, state, _, _, context in
        if stage == COPYFILE_ERR {
            return COPYFILE_QUIT
        }
        guard what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let context else {
            return COPYFILE_CONTINUE
        }
        var copied: off_t = 0
        copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
        Unmanaged<CopyFileRun>.fromOpaque(context).takeUnretainedValue().progress(Int64(copied))
        return Task.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
    }
}
