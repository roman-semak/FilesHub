import Features
import Foundation
import Observation
import os

/// State of the Uninstall App sheet: the app, its leftovers grouped by folder, what is checked,
/// and sizes as they come in.
///
/// Scanning and sizing run off the main actor (`LeftoverScanner` is a `Sendable` struct with
/// `async` methods, so they run on the global executor); only the results land here.
@MainActor
@Observable
public final class UninstallerModel: Identifiable {
    /// Leftovers of one `Library` folder.
    public struct Group: Identifiable {
        /// The folder.
        public let location: LeftoverLocation
        /// What was found in it.
        public let items: [Leftover]

        /// The folder's id.
        public var id: String {
            location.id
        }
    }

    /// The app to uninstall.
    public let app: AppBundleInfo
    /// The scanner (and so the `Library` folders) used.
    public let scanner: LeftoverScanner
    /// Everything found, in location order.
    public private(set) var leftovers: [Leftover] = []
    /// What will go to the Trash: the app and the leftovers the user left checked.
    public private(set) var checked: Set<URL>
    /// Sizes known so far, by item.
    public private(set) var sizes: [URL: Int64] = [:]
    /// `true` until the scan finished.
    public private(set) var isScanning = true
    /// Why the scan failed, if it did.
    public private(set) var scanError: String?
    /// The "Move to Trash?" confirmation is shown.
    public var isConfirming = false

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.dualpane", category: "ui.uninstaller")

    /// Creates the model; the app starts checked. Call ``load()`` to scan.
    public init(app: AppBundleInfo, scanner: LeftoverScanner) {
        self.app = app
        self.scanner = scanner
        checked = [app.url]
    }

    /// Leftovers grouped by folder, in scanner order. Empty folders are left out.
    public var groups: [Group] {
        scanner.locations.compactMap { location in
            let items = leftovers.filter { $0.location == location }
            return items.isEmpty ? nil : Group(location: location, items: items)
        }
    }

    /// Checked items that will go to the Trash (system items never do).
    public var checkedCount: Int {
        (checked.contains(app.url) ? 1 : 0) + leftovers.count { $0.isRemovable && checked.contains($0.url) }
    }

    /// The size of the checked items known so far.
    public var checkedSize: Int64 {
        checked.reduce(0) { $0 + (sizes[$1] ?? 0) }
    }

    /// Whether the size of every checked item is known.
    public var areSizesComplete: Bool {
        checked.allSatisfy { sizes[$0] != nil }
    }

    /// Whether `url` is checked.
    public func isChecked(_ url: URL) -> Bool {
        checked.contains(url)
    }

    /// Checks or unchecks an item. System items can't be checked.
    public func setChecked(_ isOn: Bool, for url: URL) {
        if let leftover = leftovers.first(where: { $0.url == url }), !leftover.isRemovable {
            return
        }
        guard url == app.url || leftovers.contains(where: { $0.url == url }) else { return }
        if isOn {
            checked.insert(url)
        } else {
            checked.remove(url)
        }
    }

    /// Starts scanning in the background (see ``load()``).
    public func start() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.load() }
    }

    /// Stops scanning and sizing.
    public func cancel() {
        loadTask?.cancel()
    }

    /// Scans, checks the certain matches, then computes sizes one item at a time.
    public func load() async {
        do {
            leftovers = try await scanner.scan(app)
        } catch {
            Self.logger.error("Leftover scan failed: \(error.localizedDescription, privacy: .private)")
            scanError = error.localizedDescription
        }
        checked.formUnion(leftovers.filter(\.isCheckedByDefault).map(\.url))
        isScanning = false
        for url in [app.url] + leftovers.map(\.url) {
            guard !Task.isCancelled else { return }
            sizes[url] = await LeftoverScanner.size(of: url)
        }
    }

    /// The plan for what is checked now.
    func plan() throws(UninstallerError) -> UninstallPlan {
        try UninstallPlan(app: app, leftovers: leftovers, checked: checked, scanner: scanner)
    }
}
