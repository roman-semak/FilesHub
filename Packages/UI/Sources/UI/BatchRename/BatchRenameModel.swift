import Core
import Features
import Foundation
import Observation
import os
import VFS

/// State of the Batch Rename sheet: the items, the rules the user edits, and the live preview.
///
/// The preview is computed off the main actor (a regex over thousands of names shouldn't stall
/// typing) and is tagged with the rules it was made from, so Rename is only enabled for a
/// preview that matches what is on screen.
@MainActor
@Observable
public final class BatchRenameModel: Identifiable {
    /// The items' file system.
    public let provider: any FileSystemProvider
    /// The items to rename, in pane order (the order drives `[C]`).
    public let items: [FileItem]
    /// The rules being edited. Every change schedules a new preview.
    public var rules = RenameRules() {
        didSet { schedulePreview() }
    }

    /// The latest preview.
    public private(set) var preview: RenamePreview
    /// `true` until the folders' full listings (hidden items included) are loaded.
    public private(set) var isLoading = true
    /// Why a folder couldn't be listed; collisions with items in it may then go unflagged
    /// (the engine still refuses to overwrite them).
    public private(set) var loadError: String?

    @ObservationIgnored private let forbiddenCharacters: Set<Character>
    @ObservationIgnored private var siblings: [FileItem] = []
    @ObservationIgnored private var previewRules: RenameRules?
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    private static let logger = Logger(subsystem: "app.dualpane", category: "ui.batch-rename")

    /// Creates the model. Call ``load()`` to list the folders and build the first preview.
    /// - Parameter forbiddenCharacters: what names on `provider` may not contain
    ///   (``RenamePlanner/localForbiddenCharacters`` on the local disk).
    public init(provider: any FileSystemProvider, items: [FileItem], forbiddenCharacters: Set<Character>) {
        self.provider = provider
        self.items = items
        self.forbiddenCharacters = forbiddenCharacters
        preview = RenamePreview(
            rows: items.map { RenameRow(item: $0, newName: $0.name, issues: [.unchanged]) },
            error: nil
        )
    }

    /// Whether Rename may run now: folders listed, preview up to date and free of problems.
    public var canRename: Bool {
        !isLoading && previewRules == rules && preview.canRename
    }

    /// Lists every folder the items are in (to catch collisions with items that aren't renamed),
    /// then builds the preview.
    public func load() async {
        let folders = Set(items.compactMap(\.path.parent))
        var listed: [FileItem] = items
        for folder in folders.sorted(by: { $0.string < $1.string }) {
            do {
                listed += try await provider.listAll(folder)
            } catch {
                Self.logger.error("Listing for batch rename failed: \(error.localizedDescription, privacy: .private)")
                loadError = error.localizedDescription
            }
        }
        siblings = listed
        isLoading = false
        await updatePreview()
    }

    /// Recomputes the preview for the current rules now.
    public func updatePreview() async {
        previewTask?.cancel()
        let rules = rules
        let planner = RenamePlanner(rules: rules, forbiddenCharacters: forbiddenCharacters)
        let result = await Self.compute(planner, items: items, siblings: siblings)
        // A newer edit may have finished first; keep only the preview of the current rules.
        guard rules == self.rules else { return }
        preview = result
        previewRules = rules
    }

    /// Debounces typing: one preview per pause, not per keystroke.
    private func schedulePreview() {
        previewTask?.cancel()
        guard !isLoading else { return }
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            await self?.updatePreview()
        }
    }

    /// `nonisolated` + `async`: runs on the global executor, off the main thread.
    private nonisolated static func compute(
        _ planner: RenamePlanner,
        items: [FileItem],
        siblings: [FileItem]
    ) async -> RenamePreview {
        planner.preview(of: items, siblings: siblings)
    }
}
