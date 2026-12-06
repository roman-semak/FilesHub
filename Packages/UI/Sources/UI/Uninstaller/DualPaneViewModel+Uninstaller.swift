import AppKit
import Core
import Features
import Foundation
import Operations

/// An alert about the uninstaller: a refused app, a failure, or what an uninstall left behind.
public struct UninstallNotice: Identifiable, Sendable {
    /// Unique per notice.
    public let id = UUID()
    /// The alert's title.
    public let title: String
    /// The details.
    public let message: String
    /// The bundle id of a running app the user may quit from the alert.
    public let quitBundleIdentifier: String?
    /// The app's name, for the "Quit" button.
    public let appName: String?
}

/// Uninstall App: picking the app, the review sheet, and the Trash operation.
public extension DualPaneViewModel {
    /// Runs the window's tool commands (they open their own dialog). `false` for other commands.
    internal func performToolCommand(_ command: PaneCommand, from side: Side) -> Bool {
        switch command {
        case .uninstallApp:
            showUninstaller(from: side)
            return true
        default:
            return false
        }
    }

    /// Uninstalls the `.app` under the cursor of the pane at `side` when it is on the local disk;
    /// otherwise asks the user to pick an app (the panel opens in `/Applications`).
    func showUninstaller(from side: Side) {
        let environment = uninstallerEnvironment
        if let url = appURL(atCursorOf: side) {
            Task { await openUninstaller(for: url) }
            return
        }
        Task {
            guard let url = await environment.chooseApp() else { return }
            await openUninstaller(for: url)
        }
    }

    /// Reads the app, applies the refusal rules, and opens the review sheet (which starts scanning).
    func openUninstaller(for url: URL) async {
        let environment = uninstallerEnvironment
        let info: AppBundleInfo
        do {
            info = try await AppBundleInfo.load(from: url, readsSignature: environment.readsSignature)
        } catch {
            uninstallNotice = UninstallNotice(
                title: String(localized: "Can’t Uninstall", bundle: .module),
                message: error.localizedDescription, quitBundleIdentifier: nil, appName: nil
            )
            return
        }
        if let refusal = refusal(for: info) {
            uninstallNotice = notice(for: refusal, app: info)
            return
        }
        let model = UninstallerModel(
            app: info,
            scanner: LeftoverScanner(home: environment.home, systemLibrary: environment.systemLibrary)
        )
        uninstaller = model
        model.start()
    }

    /// Moves the checked items to the Trash as one operation (progress, cancel, undo).
    /// Refusal rules are checked again: the app may have been launched while the sheet was open.
    func confirmUninstall(_ model: UninstallerModel) async {
        guard let provider = fileURLProvider else {
            NSSound.beep()
            return
        }
        if let refusal = refusal(for: model.app) {
            uninstallNotice = notice(for: refusal, app: model.app)
            return
        }
        model.cancel()
        uninstaller = nil
        let history = history
        do {
            let plan = try model.plan()
            let report = try await UninstallExecutor.run(plan, on: provider) { request in
                await history.run(request)
            }
            uninstallNotice = UninstallReportText.notice(for: report, plan: plan)
        } catch {
            uninstallNotice = UninstallNotice(
                title: String(localized: "Can’t Uninstall", bundle: .module),
                message: error.localizedDescription, quitBundleIdentifier: nil, appName: nil
            )
        }
    }

    /// Closes the sheet without changing anything.
    func dismissUninstaller() {
        uninstaller?.cancel()
        uninstaller = nil
    }

    /// Quits the running app the notice is about.
    func quitApp(for notice: UninstallNotice) {
        uninstallNotice = nil
        if let identifier = notice.quitBundleIdentifier {
            uninstallerEnvironment.quit(identifier)
        }
    }

    private func refusal(for app: AppBundleInfo) -> UninstallRefusal? {
        let environment = uninstallerEnvironment
        return UninstallRefusal.check(
            app,
            ownBundleIdentifier: environment.ownBundleIdentifier,
            ownBundleURL: environment.ownBundleURL,
            isRunning: environment.isRunning(app.bundleIdentifier)
        )
    }

    private func notice(for refusal: UninstallRefusal, app: AppBundleInfo) -> UninstallNotice {
        UninstallNotice(
            title: String(localized: "Can’t Uninstall “\(app.name)”", bundle: .module),
            message: refusal.message,
            quitBundleIdentifier: refusal.isRunningApp ? app.bundleIdentifier : nil,
            appName: app.name
        )
    }

    /// The `.app` under the cursor, when the pane shows the local disk.
    private func appURL(atCursorOf side: Side) -> URL? {
        let pane = pane(side)
        guard let local = fileURLProvider, pane.provider.id == local.id,
              let item = pane.cursorItem, item.kind == .directory,
              item.name.lowercased().hasSuffix(".app")
        else { return nil }
        return URL(fileURLWithPath: item.path.string, isDirectory: true)
    }
}

/// What the user is told after an uninstall that didn't move everything, or left system items.
enum UninstallReportText {
    /// How many items are listed by name.
    static let listLimit = 10

    /// `nil` when everything checked went to the Trash and nothing was left in `/Library`.
    static func notice(for report: UninstallReport, plan: UninstallPlan) -> UninstallNotice? {
        var lines: [String] = []
        if !report.isComplete {
            lines.append(String(
                localized: "Moved \(report.trashed.count) of \(plan.items.count) items to the Trash. Still in place:",
                bundle: .module
            ))
            lines += report.notTrashed.prefix(listLimit).map(\.path)
            if report.notTrashed.count > listLimit {
                lines.append(String(localized: "…and \(report.notTrashed.count - listLimit) more.", bundle: .module))
            }
        }
        if !plan.leftAlone.isEmpty {
            lines.append(String(
                localized: "\(plan.leftAlone.count) items in /Library need administrator rights and were not removed.",
                bundle: .module
            ))
        }
        guard !lines.isEmpty else { return nil }
        return UninstallNotice(
            title: report.isComplete
                ? String(localized: "Uninstalled “\(plan.app.name)”", bundle: .module)
                : String(localized: "Uninstalled “\(plan.app.name)” Partly", bundle: .module),
            message: lines.joined(separator: "\n"),
            quitBundleIdentifier: nil,
            appName: nil
        )
    }
}
