import Core
import Foundation
import VFS

extension LocalProvider: NativeCopyingProvider {
    /// Copies a file with its extended attributes, ACLs, permissions and dates. A symlink is
    /// copied as a link, never followed.
    ///
    /// - Same APFS volume, no overwrite: `clonefile(2)`. A clone appears in one atomic step, already
    ///   complete, so it needs no temp file. That matters: temp + rename doubles the time of
    ///   copying many small files (measured: 10k files, 1.4 s vs 2.5 s).
    /// - Otherwise: `copyfile(3)` (`COPYFILE_ALL`) into `.<name>.<random>.dpart`, `fsync`, then an
    ///   atomic rename, so an interrupted copy never shows up under the real name.
    public func copy(
        _ from: VFSPath,
        to: VFSPath,
        options: WriteOptions,
        progress: @Sendable (Int64) -> Void
    ) async throws {
        let (size, sourceModified) = try Self.checkCopy(from, to: to, overwrite: options.overwrite)
        guard let parent = to.parent else { throw VFSError.alreadyExists(to) }
        if !options.overwrite {
            // A clone is instant: report it as done and give cancellation its last chance first.
            progress(size)
            try Task.checkCancellation()
            if try Self.clone(from, to: to) {
                // The clone already has the source's dates; only an explicit different one is applied.
                if let modified = options.modified, abs(modified.timeIntervalSince(sourceModified)) > 1e-6 {
                    try? Self.setModified(modified, path: to.string, reportAs: to)
                }
                return
            }
        }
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

    private static func setModified(_ date: Date, path: String, reportAs destination: VFSPath) throws {
        let seconds = date.timeIntervalSince1970.rounded(.down)
        let mtime = timespec(tv_sec: Int(seconds), tv_nsec: Int((date.timeIntervalSince1970 - seconds) * 1e9))
        var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), mtime]
        guard utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw VFSError.lastPOSIX(path: destination)
        }
    }

    /// Tries `clonefile`. Returns `false` when cloning isn't possible here (another volume, not
    /// APFS), so the caller copies instead.
    private static func clone(_ from: VFSPath, to: VFSPath) throws -> Bool {
        guard clonefile(from.string, to.string, UInt32(CLONE_NOFOLLOW)) != 0 else { return true }
        switch errno {
        case ENOTSUP, EXDEV, EINVAL, EPERM:
            return false
        case EEXIST:
            throw VFSError.alreadyExists(to)
        case ENOENT:
            // The source exists (checked before), so it's the destination folder that's missing.
            throw VFSError.notFound(to.parent ?? to)
        default:
            throw VFSError.lastPOSIX(path: to)
        }
    }

    /// Validates source and destination. Returns the source size and modification date.
    private static func checkCopy(_ from: VFSPath, to: VFSPath, overwrite: Bool) throws -> (Int64, Date) {
        var source = Darwin.stat()
        guard lstat(from.string, &source) == 0 else { throw VFSError.lastPOSIX(path: from) }
        guard source.st_mode & S_IFMT != S_IFDIR else { throw VFSError.isADirectory(from) }
        var target = Darwin.stat()
        if lstat(to.string, &target) == 0 {
            guard target.st_mode & S_IFMT != S_IFDIR else { throw VFSError.isADirectory(to) }
            guard overwrite else { throw VFSError.alreadyExists(to) }
        }
        let mtime = source.st_mtimespec
        return (Int64(source.st_size), Date(timeIntervalSince1970: Double(mtime.tv_sec) + Double(mtime.tv_nsec) / 1e9))
    }

    /// Applies the requested date, flushes the temp file to disk and renames it into place.
    private static func finish(temp: String, destination: VFSPath, options: WriteOptions) throws {
        if let modified = options.modified {
            try setModified(modified, path: temp, reportAs: destination)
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
