import Connections
import Core
import Foundation
import VFS

/// A failed connection attempt, for the alert.
public struct ConnectionFailure: Identifiable, Sendable {
    public let id = UUID()
    /// The server's name.
    public let serverName: String
    /// What went wrong, already localised.
    public let message: String
    /// Extra detail (e.g. the system's network error), if any.
    public let detail: String?
}

public extension DualPaneViewModel {
    /// Connects to a saved server and shows it in the active tab.
    func connect(to profile: ConnectionProfile) async {
        guard let servers else { return }
        let side = activeSide
        do {
            let (provider, folder) = try await servers.open(profile)
            let pane = PaneViewModel(
                provider: provider, path: folder, sortOrder: activePane.sortOrder, showsHidden: activePane.showsHidden
            )
            pane.adoptView(of: activePane)
            pane.locationName = profile.displayAddress
            // Opening a file on a server edits a local copy (the same as F4).
            pane.onOpenFile = { [weak self] item in self?.editRemote(item, on: provider) }
            wireArchives(pane)
            tabs(side).replaceSelected(with: pane)
        } catch {
            // Closing a password prompt or the cloud sign-in sheet is the user's choice, not a failure.
            if ServerEditorModel.isCancellation(error)
                || (error as? CancellableConnectionError)?.isCancelledByUser == true
            {
                return
            }
            let localized = error as? LocalizedError
            connectionError = ConnectionFailure(
                serverName: profile.name,
                message: localized?.errorDescription ?? error.localizedDescription,
                detail: localized?.failureReason
            )
        }
    }

    /// Opens the Connect to Server sheet.
    func showConnectToServer() {
        if servers != nil {
            serverSheet = .list
        }
    }

    /// Handles a click or menu choice on a server in the sidebar.
    internal func handle(_ action: SidebarView.ServerAction) {
        switch action {
        case let .connect(profile):
            Task { await connect(to: profile) }
        case let .edit(profile):
            serverSheet = .edit(profile, isNew: false)
        case let .disconnect(profile):
            Task {
                // Finder disks served from this connection go first: their provider is about to close.
                await mounts?.unmountAll(of: profile.providerID)
                await servers?.disconnect(profile)
            }
        case .add:
            serverSheet = .edit(ConnectionProfile(name: "", kind: .sftp, host: ""), isNew: true)
        }
    }

    /// F4: local files open in their default app, files on a server get a remote-edit session.
    internal func edit(from pane: PaneViewModel) {
        guard let item = pane.cursorItem, item.kind != .directory else { return }
        if let local = fileURLProvider, pane.operationProvider.id == local.id {
            localOpenFile?(item)
        } else {
            editRemote(item, on: pane.operationProvider)
        }
    }

    internal func editRemote(_ item: FileItem, on provider: any FileSystemProvider) {
        guard let remoteEdits else { return }
        Task { await remoteEdits.edit(item, on: provider) }
    }

    /// The saved server shown in the active pane, if it shows one.
    var activeServer: ConnectionProfile? {
        servers?.profile(for: activePane.provider.id)
    }

    internal func makeLocalPane(_ provider: any FileSystemProvider, at folder: VFSPath) -> PaneViewModel {
        let pane = PaneViewModel(
            provider: provider, path: folder, sortOrder: activePane.sortOrder, showsHidden: activePane.showsHidden
        )
        pane.adoptView(of: activePane)
        pane.onOpenFile = localOpenFile
        pane.previewURL = localPreviewURL
        pane.gitStatusSource = localGitStatus
        pane.onDidNavigate = { [weak sidebar] in sidebar?.noteVisit($0) }
        wireArchives(pane)
        return pane
    }
}
