import Core
import Foundation
import os
import VFS

/// The local disk. `VFSPath` maps 1:1 to POSIX paths (`/Users/roman` is `/Users/roman`).
///
/// It is a plain `Sendable` struct with no mutable state, so it can be shared freely between tasks.
/// The work is done with POSIX syscalls (`readdir`, `lstat`, `pread`, `renamex_np`) because they
/// give exact `errno` codes for ``VFSError`` and avoid `FileManager` overhead on huge folders.
///
/// The syscalls block. They run inside `Task`s on the cooperative thread pool, never on the main
/// actor. Slow network volumes may need a dedicated executor later (see ROADMAP risks).
public struct LocalProvider: FileSystemProvider {
    public let id: ProviderID
    public let capabilities: ProviderCapabilities = [.readWrite, .watch, .randomAccess, .trash, .nativeCopy]

    private let batchSize: Int
    private let chunkSize: Int

    /// - Parameters:
    ///   - batchSize: entries per `list` batch. Small enough for the first rows to appear fast.
    ///   - chunkSize: bytes per `read` chunk.
    public init(id: ProviderID = ProviderID("local"), batchSize: Int = 500, chunkSize: Int = 1 << 20) {
        self.id = id
        self.batchSize = max(1, batchSize)
        self.chunkSize = max(1, chunkSize)
    }

    // MARK: Listing

    public func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        let batchSize = batchSize
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Self.enumerate(path, batchSize: batchSize) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func enumerate(
        _ path: VFSPath,
        batchSize: Int,
        yield: ([FileItem]) -> Void
    ) throws {
        guard let dir = opendir(path.string) else { throw VFSError.lastPOSIX(path: path) }
        defer { closedir(dir) }
        let dirFD = dirfd(dir)

        var batch: [FileItem] = []
        batch.reserveCapacity(batchSize)
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(dir) else {
                if errno != 0 {
                    throw VFSError.lastPOSIX(path: path)
                }
                break
            }
            // `d_name` is a fixed-size C char array (a tuple in Swift). Read only `d_namlen` bytes of it.
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                decodeFileSystemName(raw.prefix(Int(entry.pointee.d_namlen)))
            }
            if name == "." || name == ".." {
                continue
            }

            var info = Darwin.stat()
            guard fstatat(dirFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                // The entry vanished between readdir and stat: skip it, the watcher will report it.
                if errno == ENOENT {
                    continue
                }
                throw VFSError.lastPOSIX(path: path.appendingOrSelf(name))
            }
            let isLink = info.st_mode & S_IFMT == S_IFLNK
            batch.append(FileItem(
                path: path.appendingOrSelf(name),
                stat: info,
                symlinkTarget: isLink ? readLinkTarget(dirFD: dirFD, name) : nil
            ))
            if batch.count == batchSize {
                yield(batch)
                batch.removeAll(keepingCapacity: true)
            }
        }
        if !batch.isEmpty {
            yield(batch)
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        var info = Darwin.stat()
        guard lstat(path.string, &info) == 0 else { throw VFSError.lastPOSIX(path: path) }
        let isLink = info.st_mode & S_IFMT == S_IFLNK
        return FileItem(path: path, stat: info, symlinkTarget: isLink ? readLinkTarget(path.string) : nil)
    }

    // MARK: Reading

    public func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        let chunkSize = chunkSize
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Self.readFile(path, range: range, chunkSize: chunkSize) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func readFile(
        _ path: VFSPath,
        range: Range<Int64>?,
        chunkSize: Int,
        yield: (Data) -> Void
    ) throws {
        let fd = open(path.string, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw VFSError.lastPOSIX(path: path) }
        defer { close(fd) }

        var info = Darwin.stat()
        guard fstat(fd, &info) == 0 else { throw VFSError.lastPOSIX(path: path) }
        guard info.st_mode & S_IFMT != S_IFDIR else { throw VFSError.isADirectory(path) }

        var offset = max(0, range?.lowerBound ?? 0)
        let end = min(range?.upperBound ?? Int64(info.st_size), Int64(info.st_size))
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while offset < end {
            try Task.checkCancellation()
            let wanted = Int(min(Int64(chunkSize), end - offset))
            let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, wanted, off_t(offset)) }
            if count < 0 {
                if errno == EINTR {
                    continue
                }
                throw VFSError.lastPOSIX(path: path)
            }
            if count == 0 {
                break
            } // the file shrank while reading
            yield(Data(buffer[0 ..< count]))
            offset += Int64(count)
        }
    }

    // MARK: Writing

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try LocalFileWriter(destination: path, options: options)
    }

    // MARK: Mutations

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        var info = Darwin.stat()
        guard lstat(from.string, &info) == 0 else { throw VFSError.lastPOSIX(path: from) }
        guard !to.hasPrefix(from) else { throw VFSError.cannotMoveIntoItself(from) }
        // RENAME_EXCL makes the kernel refuse to replace an existing destination. There is no
        // check-then-rename race, so a move can never silently clobber a file.
        guard renamex_np(from.string, to.string, UInt32(RENAME_EXCL)) == 0 else {
            switch errno {
            case EXDEV: throw VFSError.crossDevice(from: from, to: to)
            case EEXIST: throw VFSError.alreadyExists(to)
            case EINVAL: throw VFSError.cannotMoveIntoItself(from)
            case ENOENT: throw VFSError.notFound(to.parent ?? to)
            default: throw VFSError.lastPOSIX(path: to)
            }
        }
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        guard !path.isRoot else { throw VFSError.unsupported("delete /") }
        var info = Darwin.stat()
        guard lstat(path.string, &info) == 0 else { throw VFSError.lastPOSIX(path: path) }

        guard info.st_mode & S_IFMT == S_IFDIR else {
            guard unlink(path.string) == 0 else { throw VFSError.lastPOSIX(path: path) }
            return
        }
        if recursive {
            do {
                try FileManager().removeItem(atPath: path.string)
            } catch {
                throw VFSError.fileManager(error, path: path)
            }
        } else if rmdir(path.string) != 0 {
            // Some file systems report a non-empty directory as EEXIST instead of ENOTEMPTY.
            throw errno == EEXIST ? VFSError.directoryNotEmpty(path) : VFSError.lastPOSIX(path: path)
        }
    }

    public func makeDirectory(_ path: VFSPath) async throws {
        guard mkdir(path.string, 0o777) == 0 else {
            throw errno == ENOENT ? VFSError.notFound(path.parent ?? path) : VFSError.lastPOSIX(path: path)
        }
    }

    // MARK: Watching

    public func watch(_ path: VFSPath) -> AsyncStream<ChangeEvent>? {
        LocalDirectoryWatcher.stream(for: path)
    }
}

extension VFSPath {
    /// Appends a name that came from the OS (readdir, FSEvents). Such a name never contains `/`,
    /// so failure is impossible in practice. If it happens anyway, `self` is returned and logged.
    func appendingOrSelf(_ name: String) -> VFSPath {
        do {
            return try appending(name)
        } catch {
            Logger.local.fault("Unexpected file name from the OS: \(name, privacy: .private)")
            return self
        }
    }
}

extension Logger {
    static let local = Logger(subsystem: "app.dualpane", category: "providers.local")
}
