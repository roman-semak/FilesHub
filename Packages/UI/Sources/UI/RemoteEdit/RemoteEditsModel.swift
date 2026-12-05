import Core
import Features
import Foundation
import Observation
import VFS

/// The UI side of editing remote files (F4 on a server): opens copies in their apps, lists the
/// sessions, and asks about conflicts. Shared by all windows; the work happens in ``RemoteEditor``.
@MainActor
@Observable
public final class RemoteEditsModel {
    /// Every session, oldest first.
    public private(set) var sessions: [RemoteEditSession] = []
    /// A file that couldn't be opened, for the alert.
    public var openError: OpenFailure?
    /// A session the user wants to stop although its copy has changes the server doesn't have.
    public var stopNeedingConfirmation: RemoteEditSession?
    /// Conflicts the user answered "Not Now" to; asked again from the sessions list.
    private var postponed: Set<UUID> = []

    /// A failed "open", already localised.
    public struct OpenFailure: Identifiable, Sendable {
        public let id = UUID()
        public let fileName: String
        public let message: String
    }

    @ObservationIgnored private let editor: RemoteEditor
    @ObservationIgnored private let openFile: @MainActor (URL) -> Void
    @ObservationIgnored private var listener: Task<Void, Never>?

    /// - Parameters:
    ///   - editor: does the downloading, watching and uploading.
    ///   - openFile: opens a local copy in its default app (the app passes `NSWorkspace`).
    public init(editor: RemoteEditor, openFile: @escaping @MainActor (URL) -> Void) {
        self.editor = editor
        self.openFile = openFile
        let updates = editor.updates
        // `[weak self]`: the stream lives as long as the editor; it must not keep this model alive.
        listener = Task { [weak self] in
            for await sessions in updates {
                self?.apply(sessions)
            }
        }
    }

    /// Creates the model with its own ``RemoteEditor`` keeping copies in `cacheFolder` on `local`.
    public convenience init(
        local: any FileSystemProvider,
        cacheFolder: VFSPath,
        openFile: @escaping @MainActor (URL) -> Void
    ) {
        self.init(editor: RemoteEditor(local: local, root: cacheFolder), openFile: openFile)
    }

    /// Moves copies left by an earlier run to the Trash (see ``RemoteEditor/trashLeftovers()``).
    public func trashLeftovers() {
        let editor = editor
        Task { await editor.trashLeftovers() }
    }

    /// The conflict to ask about now, if any.
    public var pendingConflict: RemoteEditSession? {
        sessions.first { session in
            if case .conflict = session.state {
                !postponed.contains(session.id)
            } else {
                false
            }
        }
    }

    /// Downloads `item` from `provider` (or reuses its session) and opens the copy.
    public func edit(_ item: FileItem, on provider: any FileSystemProvider) async {
        do {
            let session = try await editor.open(item, on: provider)
            openFile(URL(fileURLWithPath: session.localPath.string))
        } catch {
            openError = OpenFailure(fileName: item.name, message: error.localizedDescription)
        }
    }

    /// Settles a conflict.
    public func resolve(_ session: RemoteEditSession, _ resolution: RemoteEditor.Resolution) {
        postponed.remove(session.id)
        Task { await editor.resolve(session.id, resolution) }
    }

    /// Leaves a conflict for later.
    public func postpone(_ session: RemoteEditSession) {
        postponed.insert(session.id)
    }

    /// Asks about a postponed conflict again.
    public func showConflict(_ session: RemoteEditSession) {
        postponed.remove(session.id)
    }

    /// Uploads again after a failure.
    public func retry(_ session: RemoteEditSession) {
        Task { await editor.uploadIfChanged(session.id) }
    }

    /// Opens the local copy again (e.g. after its window was closed).
    public func reopen(_ session: RemoteEditSession) {
        openFile(URL(fileURLWithPath: session.localPath.string))
    }

    /// Stops a session. If the copy has changes the server doesn't have, asks first.
    public func stop(_ session: RemoteEditSession) async {
        if await editor.hasUnuploadedChanges(session.id) {
            stopNeedingConfirmation = session
        } else {
            await editor.stop(session.id)
        }
    }

    /// Stops a session and discards its copy, unuploaded changes included.
    public func stopDiscardingChanges(_ session: RemoteEditSession) {
        stopNeedingConfirmation = nil
        Task { await editor.stop(session.id) }
    }

    /// For tests that report a save by hand (the in-memory disk can't watch).
    var editorForTests: RemoteEditor {
        editor
    }

    private func apply(_ sessions: [RemoteEditSession]) {
        self.sessions = sessions
        let conflicted = Set(sessions.filter {
            if case .conflict = $0.state {
                true
            } else {
                false
            }
        }.map(\.id))
        postponed.formIntersection(conflicted)
    }
}
