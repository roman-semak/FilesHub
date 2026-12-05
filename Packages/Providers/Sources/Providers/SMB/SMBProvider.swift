import Connections
import Core
import Foundation
import os
import VFS

/// Everything an SMB provider needs besides the profile.
public struct SMBConnectionContext: Sendable {
    /// Saved passwords.
    public var secrets: any SecretStore
    /// Asks for the password.
    public var prompter: any AuthPrompter
    /// Mounts shares; ``NetFSMounter`` in the app.
    public var mounter: any SMBMounter

    /// Creates a context.
    public init(secrets: any SecretStore, prompter: any AuthPrompter, mounter: any SMBMounter = NetFSMounter()) {
        self.secrets = secrets
        self.prompter = prompter
        self.mounter = mounter
    }
}

/// An SMB share, mounted by the system and then used like a local folder (ADR 0012).
///
/// Paths are relative to the share: `/` is the share's root, never `/Volumes/…`. Everything after
/// the mount is ``LocalProvider`` on the mount point, so copies keep extended attributes and
/// Finder sees the same files. Quirks of a network volume are reflected in the capabilities:
/// no Trash (SMB volumes have none; delete is permanent and the UI must confirm it) and no
/// watching (FSEvents only reports this Mac's own changes there).
public actor SMBProvider: FileSystemProvider, NativeCopyingProvider {
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "smb")
    private static let maxPrompts = 3

    public nonisolated let id: ProviderID
    public nonisolated let capabilities: ProviderCapabilities = [.readWrite, .randomAccess, .nativeCopy]

    private let profile: ConnectionProfile
    private let context: SMBConnectionContext
    private let local = LocalProvider(id: ProviderID("smb-mount"))
    private var mount: SMBMount?
    private var mounting: Task<SMBMount, any Error>?

    /// Creates a provider for a saved SMB profile. Nothing is mounted until the first call.
    public init(profile: ConnectionProfile, context: SMBConnectionContext) {
        id = profile.providerID
        self.profile = profile
        self.context = context
    }

    /// The share's URL, without user name or password (those go to NetFS separately).
    nonisolated var shareURL: URL? {
        var components = URLComponents()
        components.scheme = "smb"
        components.host = profile.host
        components.port = profile.port
        components.path = "/" + (profile.share ?? "")
        return components.url
    }

    // MARK: Connection

    /// Mounts now (e.g. for "Test connection") and returns the start folder (`/`).
    public func connect() async throws -> VFSPath {
        _ = try await ready()
        return .root
    }

    /// Unmounts the share if this provider mounted it.
    public func disconnect() async {
        mounting?.cancel()
        mounting = nil
        if let mount {
            self.mount = nil
            await context.mounter.unmount(mount)
        }
    }

    private func ready() async throws -> SMBMount {
        if let mount {
            if context.mounter.isMounted(mount) {
                return mount
            }
            // Ejected in Finder or dropped by the server: mount again.
            Self.logger.notice("The share was unmounted; mounting it again")
            self.mount = nil
        }
        if let mounting {
            return try await mounting.value
        }
        let profile = profile, context = context, url = shareURL
        let task = Task { try await Self.login(profile: profile, context: context, url: url) }
        mounting = task
        defer { mounting = nil }
        let ready = try await task.value
        mount = ready
        return ready
    }

    private static func login(
        profile: ConnectionProfile,
        context: SMBConnectionContext,
        url: URL?
    ) async throws -> SMBMount {
        guard let url else { throw RemoteError.unreachable(profile.host) }
        let key = SecretKey(profileID: profile.id, kind: .password)
        var password = profile.user == nil ? nil : try? await context.secrets.secret(for: key)
        var toSave: String?
        var prompts = 0
        while true {
            do {
                // A user without a saved password is asked first rather than sending an empty one.
                if profile.user != nil, password == nil {
                    (password, toSave) = try await ask(profile, context, failedBefore: prompts > 0)
                    prompts += 1
                }
                let mount = try await context.mounter.mount(url, user: profile.user, password: password)
                if let toSave {
                    try? await context.secrets.setSecret(toSave, for: key)
                }
                return mount
            } catch SMBMountError.authenticationFailed where profile.user != nil && prompts < maxPrompts {
                password = nil
                prompts = max(prompts, 1)
            } catch let error as SMBMountError {
                throw remoteError(error)
            }
        }
    }

    private static func ask(
        _ profile: ConnectionProfile, _ context: SMBConnectionContext, failedBefore: Bool
    ) async throws -> (String, String?) {
        guard let answer = await context.prompter.password(for: profile, failedBefore: failedBefore) else {
            throw RemoteError.cancelledByUser
        }
        return (answer.secret, answer.remember ? answer.secret : nil)
    }

    private static func remoteError(_ error: SMBMountError) -> RemoteError {
        switch error {
        case .authenticationFailed: .authenticationFailed
        case .unreachable: .unreachable(String(localized: "The server didn’t answer.", bundle: .module))
        case .noSuchShare: .serverFailure(String(localized: "The server has no such share.", bundle: .module))
        case let .failed(status): .serverFailure("NetFS \(status)")
        }
    }

    // MARK: Paths

    /// The path on this Mac of a share path.
    private func onDisk(_ path: VFSPath, _ mount: SMBMount) throws -> VFSPath {
        var result = try VFSPath(mount.point.path)
        for component in path.components {
            result = try result.appending(component)
        }
        return result
    }

    /// Runs `body` on the mounted share, turning paths in errors back into share paths.
    private func onShare<T>(_ body: (SMBMount) async throws -> T) async throws -> T {
        let mount = try await ready()
        do {
            return try await body(mount)
        } catch {
            throw SMBPaths(mount: mount).rebase(error)
        }
    }

    // MARK: FileSystemProvider

    public nonisolated func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let target = try await self.localTarget(path)
                    for try await batch in target.local.list(target.path) {
                        continuation.yield(batch.compactMap(target.paths.rebase))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public nonisolated func read(_ path: VFSPath, range: Range<Int64>?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let target = try await self.localTarget(path)
                    for try await chunk in target.local.read(target.path, range: range) {
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Where a share path is on this Mac, for the streaming calls.
    private struct LocalTarget {
        let local: LocalProvider
        let path: VFSPath
        let paths: SMBPaths
    }

    private func localTarget(_ path: VFSPath) async throws -> LocalTarget {
        try await onShare { mount in
            try LocalTarget(local: local, path: onDisk(path, mount), paths: SMBPaths(mount: mount))
        }
    }

    public func stat(_ path: VFSPath) async throws -> FileItem {
        try await onShare { mount in
            let item = try await local.stat(onDisk(path, mount))
            guard let shared = SMBPaths(mount: mount).rebase(item) else { throw VFSError.notFound(path) }
            return shared
        }
    }

    public func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try await onShare { mount in
            let writer = try await local.write(onDisk(path, mount), options: options)
            return SMBFileWriter(base: writer, paths: SMBPaths(mount: mount))
        }
    }

    public func move(_ from: VFSPath, to: VFSPath) async throws {
        try await onShare { try await local.move(onDisk(from, $0), to: onDisk(to, $0)) }
    }

    public func delete(_ path: VFSPath, recursive: Bool) async throws {
        guard !path.isRoot else { throw VFSError.unsupported(String(localized: "Delete", bundle: .module)) }
        try await onShare { try await local.delete(onDisk(path, $0), recursive: recursive) }
    }

    public func makeDirectory(_ path: VFSPath) async throws {
        try await onShare { try await local.makeDirectory(onDisk(path, $0)) }
    }

    public func copy(
        _ from: VFSPath, to: VFSPath, options: WriteOptions, progress: @Sendable (Int64) -> Void
    ) async throws {
        try await onShare { mount in
            try await local.copy(onDisk(from, mount), to: onDisk(to, mount), options: options, progress: progress)
        }
    }

    public nonisolated func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

/// Converts between paths on this Mac (`/Volumes/Share/a`) and share paths (`/a`).
struct SMBPaths: Sendable {
    let root: VFSPath?

    init(mount: SMBMount) {
        root = try? VFSPath(mount.point.path)
    }

    func shared(_ path: VFSPath) -> VFSPath? {
        guard let root, path.hasPrefix(root) else { return nil }
        var result = VFSPath.root
        for component in path.components.dropFirst(root.components.count) {
            guard let next = try? result.appending(component) else { return nil }
            result = next
        }
        return result
    }

    func rebase(_ item: FileItem) -> FileItem? {
        shared(item.path).map {
            FileItem(
                path: $0, kind: item.kind, size: item.size, modified: item.modified, created: item.created,
                permissions: item.permissions, isHidden: item.isHidden, symlinkTarget: item.symlinkTarget
            )
        }
    }

    /// The same error with paths on the share. Paths outside it are left as they are.
    func rebase(_ error: any Error) -> any Error {
        guard let vfs = error as? VFSError else { return error }
        return switch vfs {
        case let .crossDevice(from, to): VFSError.crossDevice(from: map(from), to: map(to))
        case let .underlying(path, underlying): VFSError.underlying(path: map(path), error: underlying)
        case .unsupported, .writerClosed, .cancelled: vfs
        default: rebaseSinglePath(vfs)
        }
    }

    private func rebaseSinglePath(_ vfs: VFSError) -> VFSError {
        switch vfs {
        case let .notFound(path): .notFound(map(path))
        case let .alreadyExists(path): .alreadyExists(map(path))
        case let .notADirectory(path): .notADirectory(map(path))
        case let .isADirectory(path): .isADirectory(map(path))
        case let .directoryNotEmpty(path): .directoryNotEmpty(map(path))
        case let .cannotMoveIntoItself(path): .cannotMoveIntoItself(map(path))
        case let .permissionDenied(path): .permissionDenied(map(path))
        default: vfs
        }
    }

    private func map(_ path: VFSPath) -> VFSPath {
        shared(path) ?? path
    }
}

/// A local writer whose errors speak in share paths.
struct SMBFileWriter: FileWriter {
    let base: any FileWriter
    let paths: SMBPaths

    func write(_ data: Data) async throws {
        do {
            try await base.write(data)
        } catch {
            throw paths.rebase(error)
        }
    }

    func commit() async throws {
        do {
            try await base.commit()
        } catch {
            throw paths.rebase(error)
        }
    }

    func abort() async {
        await base.abort()
    }
}
