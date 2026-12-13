import Connections
import Foundation
import Observation
import os

/// The app's plugins: what is installed, which are enabled, their commands, and the last error of
/// each. One per app, shared by the windows (to run commands) and Settings ▸ Plugins.
///
/// Only enabled plugins get a ``PluginRuntime``; a disabled plugin's script is never evaluated.
@MainActor
@Observable
public final class PluginManager {
    /// A command an enabled, loaded plugin offers.
    public struct Command: Identifiable, Equatable, Sendable {
        /// `plugin.<pluginId>.<commandId>`.
        public let id: PluginCommandID
        /// The command's title.
        public let title: String
        /// The plugin's name (the palette's subtitle).
        public let pluginName: String
        /// The manifest's default shortcut, in `keymap.json` spelling.
        public let shortcut: String?
    }

    /// Installed, valid plugins, sorted by name.
    public private(set) var plugins: [PluginBundle] = []
    /// Plugin folders that were skipped.
    public private(set) var issues: [PluginIssue] = []
    /// Plugin id → why it failed to load or what went wrong in its last command.
    public private(set) var errors: [String: String] = [:]
    /// Ids of the enabled plugins.
    public private(set) var enabledIDs: Set<String>
    /// Commands of the enabled plugins that loaded, in plugin then manifest order.
    public private(set) var commands: [Command] = []
    /// File systems of the enabled plugins that loaded, in plugin then manifest order (ADR 0019).
    public private(set) var locations: [Location] = []
    /// Called whenever ``commands`` changes (the keymap adds them as bindable commands).
    @ObservationIgnored public var onCommandsChanged: (@MainActor ([Command]) -> Void)?

    @ObservationIgnored var runtimes: [String: PluginRuntime] = [:]
    @ObservationIgnored private let directory: PluginDirectory
    @ObservationIgnored let enablement: PluginEnablement
    @ObservationIgnored private let timeLimit: Duration
    /// Network, Keychain and limits for provider plugins.
    @ObservationIgnored let services: PluginServices
    private static let logger = Logger(subsystem: "app.dualpane", category: "plugins")

    /// Creates a manager. Call ``reload()`` to read the folder.
    /// - Parameters:
    ///   - directory: where plugin folders are (tests use a temp folder).
    ///   - enablement: which plugins are on (tests use their own `UserDefaults` suite).
    ///   - timeLimit: the longest one script call may run.
    ///   - services: network and Keychain for provider plugins (none by default).
    public init(
        directory: PluginDirectory,
        enablement: PluginEnablement = PluginEnablement(),
        timeLimit: Duration = .seconds(2),
        services: PluginServices = PluginServices()
    ) {
        self.directory = directory
        self.enablement = enablement
        self.timeLimit = timeLimit
        self.services = services
        enabledIDs = enablement.enabledIDs
    }

    /// The manager on `~/Library/Application Support/DualPane/Plugins` and the standard defaults,
    /// with HTTPS for provider plugins and their secrets in the Keychain.
    public static func live() -> PluginManager {
        PluginManager(
            directory: PluginDirectory(url: PluginDirectory.defaultURL),
            services: PluginServices(transport: URLSessionPluginTransport(), secrets: KeychainSecretStore())
        )
    }

    /// The Plugins folder.
    public var folderURL: URL {
        directory.url
    }

    /// Reads the Plugins folder again and restarts the enabled plugins (so edits to `main.js`
    /// take effect).
    public func reload() async {
        let result = await directory.loadAll()
        plugins = result.plugins
        issues = result.issues
        enabledIDs = enablement.enabledIDs
        await shutDownAll()
        errors = [:]
        for plugin in plugins where enabledIDs.contains(plugin.id) {
            await start(plugin)
        }
        updateCommands()
    }

    /// Whether the plugin `id` is enabled.
    public func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    /// Turns a plugin on (loading its script) or off (stopping its runtime and file systems).
    /// - Parameter approvedHosts: the network hosts the user was shown and accepted. A plugin with
    ///   hosts is only turned on when they equal its manifest's current list (ADR 0019).
    public func setEnabled(_ enabled: Bool, for id: String, approvedHosts: [PluginHost]? = nil) async {
        if enabled, let approvedHosts, let plugin = plugins.first(where: { $0.id == id }),
           Set(approvedHosts) == plugin.manifest.hosts
        {
            enablement.setApprovedHosts(approvedHosts.map(\.description), for: id)
        }
        if enabled, hostsNeedingApproval(for: id) != nil {
            return
        }
        enablement.setEnabled(enabled, for: id)
        enabledIDs = enablement.enabledIDs
        await runtimes.removeValue(forKey: id)?.shutDown()
        errors[id] = nil
        if enabled, let plugin = plugins.first(where: { $0.id == id }) {
            await start(plugin)
        }
        updateCommands()
    }

    /// The command with this id, if its plugin is enabled and loaded.
    public func command(_ id: PluginCommandID) -> Command? {
        commands.first { $0.id == id }
    }

    /// Runs a command. Nothing is submitted here: the caller turns the result's actions into
    /// operation requests (``PluginOperationPlanner``) and runs them through the engine.
    public func run(_ id: PluginCommandID, context: PluginContext) async throws(PluginError) -> PluginCallResult {
        guard let runtime = runtimes[id.pluginID] else { throw .notEnabled(id.pluginID) }
        do throws(PluginError) {
            let result = try await runtime.run(id.commandID, context: context)
            errors[id.pluginID] = nil
            return result
        } catch {
            errors[id.pluginID] = error.localizedDescription
            Self.logger
                .error(
                    "Plugin \(id.pluginID, privacy: .public) failed: \(error.localizedDescription, privacy: .private)"
                )
            throw error
        }
    }

    private func start(_ plugin: PluginBundle) async {
        // A plugin whose hosts changed since the user approved them stays off until reviewed.
        guard hostsNeedingApproval(for: plugin.id) == nil else {
            errors[plugin.id] = String(
                localized: "Its network access changed. Review the hosts to turn it on again.", bundle: .module
            )
            return
        }
        do throws(PluginError) {
            let runtime = try PluginRuntime(plugin: plugin, timeLimit: timeLimit, services: services)
            try await runtime.load()
            runtimes[plugin.id] = runtime
        } catch {
            errors[plugin.id] = error.localizedDescription
        }
    }

    private func updateCommands() {
        let updated = plugins.filter { runtimes[$0.id] != nil }.flatMap { plugin in
            plugin.manifest.commands.map { command in
                Command(
                    id: PluginCommandID(pluginID: plugin.id, commandID: command.id),
                    title: command.title, pluginName: plugin.manifest.name, shortcut: command.shortcut
                )
            }
        }
        let offered = plugins.filter { runtimes[$0.id] != nil }.flatMap { plugin in
            plugin.manifest.providers.map { Location(plugin: plugin.manifest, provider: $0) }
        }
        if offered != locations {
            locations = offered
        }
        guard updated != commands else { return }
        commands = updated
        onCommandsChanged?(updated)
    }
}
