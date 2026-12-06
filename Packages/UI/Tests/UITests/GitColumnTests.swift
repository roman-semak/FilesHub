import AppKit
import Core
import Features
import Testing
import VFS
@testable import UI

/// A Git source that answers from a table and counts calls.
private actor FakeGitSource: GitStatusProviding {
    var snapshots: [VFSPath: GitStatusSnapshot] = [:]
    private(set) var calls = 0

    func set(_ snapshot: GitStatusSnapshot?, for folder: VFSPath) {
        snapshots[folder] = snapshot
    }

    func status(of folder: VFSPath) async -> GitStatusSnapshot? {
        calls += 1
        return snapshots.first { folder.hasPrefix($0.key) }?.value
    }
}

/// The pane reads Git status for its folder, and the table shows or hides the Git column.
@MainActor
struct GitColumnTests {
    private func snapshot(_ entries: [GitStatusEntry], branch: String = "main") throws -> GitStatusSnapshot {
        try GitStatusSnapshot(
            root: VFSPath("/repo"),
            report: GitStatusReport(branch: GitBranchStatus(head: branch, ahead: 2), entries: entries)
        )
    }

    private func settleGit(_ model: PaneViewModel) async {
        await model.settle()
        await model.gitTask?.value
    }

    @Test func paneLoadsStatusAndClearsItOutsideTheRepository() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/repo")
        try await provider.makeFile("/repo/a.txt")
        try await provider.makeFolder("/plain")
        let source = FakeGitSource()
        let status = try snapshot([GitStatusEntry(path: "a.txt", status: .modified)])
        try await source.set(status, for: VFSPath("/repo"))
        let model = try PaneViewModel(provider: provider, path: VFSPath("/repo"))
        model.gitStatusSource = source
        model.start()
        await settleGit(model)
        #expect(model.gitStatus == status)
        #expect(try model.gitStatus?.status(of: VFSPath("/repo/a.txt")) == .modified)

        try model.navigate(to: VFSPath("/plain"))
        #expect(model.gitStatus == nil) // cleared at once, not after git answers
        await settleGit(model)
        #expect(model.gitStatus == nil)
        #expect(model.makeSibling().gitStatusSource != nil)
    }

    @Test func fileChangesRefreshStatusDebounced() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/repo")
        let source = FakeGitSource()
        try await source.set(snapshot([]), for: VFSPath("/repo"))
        let model = try PaneViewModel(provider: provider, path: VFSPath("/repo"), debounce: .milliseconds(5))
        model.gitStatusSource = source
        model.gitRefreshDelay = .milliseconds(50)
        model.start()
        await settleGit(model)
        #expect(await source.calls == 1)

        let changed = try snapshot([GitStatusEntry(path: "new.txt", status: .untracked)])
        try await source.set(changed, for: VFSPath("/repo"))
        try await provider.makeFile("/repo/new.txt")
        for _ in 0 ..< 3 {
            try provider.watchers.emit(.created(VFSPath("/repo/new.txt")), in: VFSPath("/repo"))
        }
        try await model.waitForFlush()
        await model.gitTask?.value
        #expect(model.gitStatus == changed)
        #expect(await source.calls == 2)
    }

    @Test func panesWithoutSourceNeverAsk() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFile("/a.txt")
        let model = try PaneViewModel(provider: provider, path: VFSPath("/"))
        model.start()
        await model.settle()
        #expect(model.gitTask == nil)
        #expect(model.gitStatus == nil)
    }

    @Test func columnIsHiddenUntilARepositoryIsShown() throws {
        let coordinator = PaneTableView.Coordinator()
        let table = PaneTableView.Coordinator.makeTableView()
        coordinator.attach(table)
        let rows = try ["a.txt", "b.txt"].map { try FileItem(path: VFSPath("/repo/\($0)"), kind: .file, size: 1) }
        let snap = PaneSnapshot(version: 1, rows: rows, diff: .reloadAll)
        let column = try #require(table.tableColumns.first { $0.identifier == PaneColumn.git.identifier })
        #expect(column.isHidden)
        #expect(column.sortDescriptorPrototype == nil)

        let status = try snapshot([GitStatusEntry(path: "a.txt", status: .added)])
        coordinator.update(from: view(snap, status))
        #expect(!column.isHidden)
        let changed = try #require(coordinator.tableView(table, viewFor: column, row: 0) as? NSTableCellView)
        #expect(changed.textField?.stringValue == "A")
        #expect(changed.toolTip == GitFileStatus.added.title)
        #expect(changed.textField?.accessibilityLabel()?.contains(GitFileStatus.added.title) == true)
        let clean = try #require(coordinator.tableView(table, viewFor: column, row: 1) as? NSTableCellView)
        #expect(clean.textField?.stringValue == "")
        #expect(clean.toolTip == nil)

        coordinator.update(from: view(snap, nil))
        #expect(column.isHidden)
    }

    @Test func branchTextsForVoiceOver() {
        let branch = GitBranchStatus(head: "main", upstream: "origin/main", ahead: 1, behind: 3)
        #expect(branch.displayName == "main")
        #expect(GitBranchStatus(commit: "abcdef123456").displayName.contains("abcdef1"))
    }

    private func view(_ snapshot: PaneSnapshot, _ git: GitStatusSnapshot?) -> PaneTableView {
        PaneTableView(
            snapshot: snapshot, selectedPaths: [], cursor: nil, selectionRequest: 0, gitStatus: git,
            sortOrder: FileSortOrder(), isActive: false, accessibilityLabel: "Pane", actions: PaneTableActions()
        )
    }
}
