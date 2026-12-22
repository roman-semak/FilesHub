import AppKit
import Foundation
import Operations
import Plugins
import SwiftUI

/// A plugin's message, or why its command failed.
public struct PluginNotice: Identifiable, Sendable {
    public let id = UUID()
    /// The alert's title.
    public let title: String
    /// The text.
    public let message: String
}

/// Running plugin commands from a window (ADR 0016).
public extension DualPaneViewModel {
    /// Whether the plugin command can run now: its plugin is enabled and loaded, and no dialog is up.
    func canRunPluginCommand(_ id: PluginCommandID) -> Bool {
        isShowingPanes && plugins?.command(id) != nil
    }

    /// Runs a plugin command against the pane at `side` (the active pane) and the other pane.
    /// The script only describes operations; they run here, one after the other, through the
    /// operation engine and the undo history, like the user's own F5 / F7 / ⌘⌫.
    /// - Returns: the task doing the work (tests await it), or `nil` if the command can't run.
    @discardableResult
    func runPluginCommand(_ id: PluginCommandID, from side: Side) -> Task<Void, Never>? {
        guard let plugins, let command = plugins.command(id), isShowingPanes else {
            NSSound.beep()
            return nil
        }
        let source = pane(side)
        let target = pane(side.other)
        let context = PluginContext(
            activePath: source.path.string, otherPath: target.path.string,
            selection: source.operationTargets.map(\.path.string)
        )
        let targets = PluginTargets(
            active: .init(provider: source.provider, folder: source.path),
            other: .init(provider: target.provider, folder: target.path)
        )
        return Task { await run(command, in: plugins, context: context, targets: targets) }
    }

    private func run(
        _ command: PluginManager.Command, in plugins: PluginManager, context: PluginContext, targets: PluginTargets
    ) async {
        do throws(PluginError) {
            let result = try await plugins.run(command.id, context: context)
            // Every action is checked before the first one is submitted.
            let requests = try PluginOperationPlanner.requests(for: result.actions, targets: targets)
            if !result.messages.isEmpty {
                pluginNotice = PluginNotice(
                    title: command.pluginName,
                    message: result.messages.joined(separator: "\n\n")
                )
            }
            for request in requests {
                await history.run(request)
            }
        } catch {
            pluginNotice = PluginNotice(
                title: String(localized: "“\(command.title)” failed", bundle: .module),
                message: error.localizedDescription
            )
        }
    }
}

/// Plugin file systems in panes (ADR 0019).
public extension DualPaneViewModel {
    /// Opens a plugin's file system in the active tab, like connecting to a server.
    func openPluginLocation(_ location: PluginManager.Location) {
        Task { await showPluginLocation(location) }
    }

    /// Opens `location` and shows it in the tab that was active when asked (tests await this).
    func showPluginLocation(_ location: PluginManager.Location) async {
        guard let plugins else { return }
        let side = activeSide
        do {
            let provider = try await plugins.open(location)
            let pane = PaneViewModel(
                provider: provider, path: .root, sortOrder: activePane.sortOrder, showsHidden: activePane.showsHidden
            )
            pane.adoptView(of: activePane)
            pane.locationName = location.title
            // Opening a file edits a local copy, the same as on a server (F4).
            pane.onOpenFile = { [weak self] item in self?.editRemote(item, on: provider) }
            tabs(side).replaceSelected(with: pane)
        } catch {
            let localized = error as? LocalizedError
            connectionError = ConnectionFailure(
                serverName: location.title,
                message: localized?.errorDescription ?? error.localizedDescription,
                detail: nil
            )
        }
    }

    /// The plugin location shown in the active pane, if it shows one.
    var activePluginLocation: PluginManager.Location? {
        let id = activePane.provider.id
        return plugins?.locations.first { $0.providerIdentifier == id }
    }
}

extension View {
    /// Shows the window's plugin messages and failures.
    func pluginAlerts(_ model: DualPaneViewModel) -> some View {
        alert(
            model.pluginNotice?.title ?? "",
            isPresented: Binding(
                get: { model.pluginNotice != nil },
                set: {
                    if !$0 {
                        model.pluginNotice = nil
                    }
                }
            ),
            presenting: model.pluginNotice
        ) { _ in
            Button(String(localized: "OK", bundle: .module)) { model.pluginNotice = nil }
        } message: { notice in
            Text(notice.message)
        }
    }
}
