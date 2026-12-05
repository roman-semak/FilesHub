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
            pane.locationName = profile.displayAddress
            tabs(side).replaceSelected(with: pane)
        } catch {
            if error is CancellationError || (error as? CancellableConnectionError)?
                .isCancelledByUser == true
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
            Task { await servers?.disconnect(profile) }
        case .add:
            serverSheet = .edit(ConnectionProfile(name: "", kind: .sftp, host: ""), isNew: true)
        }
    }

    /// The saved server shown in the active pane, if it shows one.
    var activeServer: ConnectionProfile? {
        servers?.profile(for: activePane.provider.id)
    }

    internal func makeLocalPane(_ provider: any FileSystemProvider, at folder: VFSPath) -> PaneViewModel {
        let pane = PaneViewModel(
            provider: provider, path: folder, sortOrder: activePane.sortOrder, showsHidden: activePane.showsHidden
        )
        pane.onOpenFile = localOpenFile
        pane.previewURL = localPreviewURL
        pane.onDidNavigate = { [weak sidebar] in sidebar?.noteVisit($0) }
        return pane
    }
}
