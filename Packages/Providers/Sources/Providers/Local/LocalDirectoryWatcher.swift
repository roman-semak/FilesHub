import Core
import CoreServices
import Foundation
import VFS

/// Watches one directory with FSEvents and reports changes to its direct children.
///
/// FSEvents is a C API that delivers callbacks on a `DispatchQueue`, so this type is one of the
/// few allowed uses of GCD (CLAUDE.md → Concurrency). It is `@unchecked Sendable` because its
/// mutable state (`stream`) is only touched on that private serial queue. The compiler can't
/// prove that, so the class promises it by hand.
final class LocalDirectoryWatcher: @unchecked Sendable {
    private let directory: VFSPath
    /// FSEvents reports resolved paths (`/private/var/…` for `/var/…`), so events are matched against this.
    private let resolvedDirectory: String
    private let continuation: AsyncStream<ChangeEvent>.Continuation
    private let queue = DispatchQueue(label: "app.dualpane.local.watcher")
    private var stream: FSEventStreamRef?

    /// Starts watching `directory`. The stream stops when the consumer stops iterating.
    static func stream(for directory: VFSPath) -> AsyncStream<ChangeEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(10000)) { continuation in
            let watcher = LocalDirectoryWatcher(directory: directory, continuation: continuation)
            watcher.start()
            // The closure keeps `watcher` alive for as long as the stream exists.
            continuation.onTermination = { _ in watcher.stop() }
        }
    }

    private init(directory: VFSPath, continuation: AsyncStream<ChangeEvent>.Continuation) {
        self.directory = directory
        self.continuation = continuation
        resolvedDirectory = Self.realPath(directory.string) ?? directory.string
    }

    private func start() {
        queue.sync {
            var context = FSEventStreamContext(
                version: 0,
                // Unretained: `onTermination` owns the watcher and calls stop() before releasing it.
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                    | kFSEventStreamCreateFlagWatchRoot
            )
            guard let stream = FSEventStreamCreate(
                nil,
                { _, info, count, paths, flags, _ in
                    guard let info else { return }
                    let watcher = Unmanaged<LocalDirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
                    let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
                    watcher.handle(paths: paths, flags: Array(UnsafeBufferPointer(start: flags, count: count)))
                },
                &context,
                [resolvedDirectory] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.1,
                flags
            ) else {
                continuation.yield(.rescanNeeded(directory))
                continuation.finish()
                return
            }
            self.stream = stream
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
    }

    private func stop() {
        queue.sync {
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    /// Runs on `queue`.
    private func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
        let rescanFlags = FSEventStreamEventFlags(
            kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
        )
        for (path, flag) in zip(paths, flags) {
            if flag & rescanFlags != 0 {
                continuation.yield(.rescanNeeded(directory))
                continue
            }
            guard let name = directChildName(of: path) else { continue }
            let child = directory.appendingOrSelf(name)
            // FSEvents coalesces flags (a file created and deleted within the latency window has
            // both bits set), so the current state on disk decides the event.
            var info = Darwin.stat()
            if lstat(child.string, &info) != 0 {
                continuation.yield(.removed(child))
            } else if flag & FSEventStreamEventFlags(
                kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed
            ) != 0 {
                continuation.yield(.created(child))
            } else {
                continuation.yield(.modified(child))
            }
        }
    }

    /// The child name if `eventPath` is directly inside the watched directory, otherwise `nil`.
    private func directChildName(of eventPath: String) -> String? {
        let prefix = resolvedDirectory.hasSuffix("/") ? resolvedDirectory : resolvedDirectory + "/"
        guard eventPath.hasPrefix(prefix) else { return nil }
        let rest = eventPath.dropFirst(prefix.count)
        guard !rest.isEmpty, !rest.contains("/") else { return nil }
        return String(rest)
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
