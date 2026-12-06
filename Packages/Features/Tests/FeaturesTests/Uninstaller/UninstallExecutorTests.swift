import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// Plans and Trash-only execution. Items live in an in-memory file system at the fake home's paths,
/// so nothing on disk is ever moved.
struct UninstallExecutorTests {
    let fake: FakeHome
    let app: AppBundleInfo
    let memory = InMemoryProvider()

    init() throws {
        fake = try FakeHome()
        app = AppBundleInfo(
            url: fake.applications.appending(path: "Notes.app", directoryHint: .isDirectory),
            bundleIdentifier: "com.example.Notes",
            name: "Notes"
        )
    }

    private func leftover(
        _ relative: String,
        _ kind: LeftoverLocation.Kind,
        match: LeftoverMatch = .exact
    ) -> Leftover {
        let location = LeftoverLocation.userDefaults.first { $0.kind == kind } ?? LeftoverLocation(
            kind,
            relativePath: ""
        )
        let url = location.folder(in: fake.scanner.userLibrary).appending(path: relative)
        return Leftover(url: url, location: location, match: match, isDirectory: true)
    }

    private var leftovers: [Leftover] {
        [
            leftover("com.example.Notes", .applicationSupport),
            leftover("com.example.Notes", .caches),
            leftover("Notes Backup", .applicationSupport, match: .probable),
        ]
    }

    /// Creates every planned item (and its folders) in the in-memory file system.
    private func materialize(_ urls: [URL]) async throws {
        for url in urls {
            let path = try VFSPath(url.standardizedFileURL.path)
            for folder in path.lineage.dropFirst() where await (try? memory.stat(folder)) == nil {
                try await memory.makeDirectory(folder)
            }
        }
    }

    private func defaultPlan() throws -> UninstallPlan {
        let checked = Set([app.url] + leftovers.filter(\.isCheckedByDefault).map(\.url))
        return try UninstallPlan(app: app, leftovers: leftovers, checked: checked, scanner: fake.scanner)
    }

    private func exists(_ url: URL) async throws -> Bool {
        try await (try? memory.stat(VFSPath(url.standardizedFileURL.path))) != nil
    }

    @Test func defaultPlanTakesTheAppAndCertainItemsOnly() throws {
        let plan = try defaultPlan()
        #expect(plan.items == [app.url, leftovers[0].url, leftovers[1].url])
    }

    @Test func systemItemsAreNeverPlannedEvenIfChecked() throws {
        let system = LeftoverLocation.systemDefaults[0]
        let item = Leftover(
            url: system.folder(in: fake.systemLibrary).appending(path: "com.example.Notes"),
            location: system, match: .exact, isDirectory: true
        )
        let plan = try UninstallPlan(app: app, leftovers: [item], checked: [app.url, item.url], scanner: fake.scanner)
        #expect(plan.items == [app.url])
        #expect(plan.leftAlone == [item.url])
    }

    @Test func itemsOutsideLibraryFoldersAreRejected() throws {
        let location = LeftoverLocation.userDefaults[0]
        let rogue = [
            Leftover(url: fake.home.appending(path: "Documents"), location: location, match: .exact, isDirectory: true),
            Leftover(
                url: location.folder(in: fake.scanner.userLibrary),
                location: location,
                match: .exact,
                isDirectory: true
            ),
            Leftover(
                url: location.folder(in: fake.scanner.userLibrary).appending(path: "a/b"),
                location: location, match: .exact, isDirectory: true
            ),
        ]
        for item in rogue {
            #expect(throws: UninstallerError.outsideAllowedLocations(item.url)) {
                try UninstallPlan(app: app, leftovers: [item], checked: [item.url], scanner: fake.scanner)
            }
        }
        #expect(throws: UninstallerError.nothingSelected) {
            try UninstallPlan(app: app, leftovers: leftovers, checked: [], scanner: fake.scanner)
        }
    }

    @Test func theEngineOnlyEverReceivesTrash() async throws {
        let plan = try defaultPlan()
        try await materialize(plan.items)
        let recorder = RequestRecorder()
        let runner = UninstallExecutor.direct(resolver: ScriptedAnswers())
        let report = try await UninstallExecutor.run(plan, on: memory) { request in
            await recorder.record(request)
            return await runner(request)
        }
        #expect(await recorder.kinds == [.trash])
        #expect(report.state.skipped == 0)
        #expect(report.trashed == plan.items)
        #expect(report.isComplete)
        for url in plan.items {
            #expect(try await !exists(url))
        }
        // In the Trash, not gone: the app and both folders named after the bundle id.
        #expect(try await memory.listAll(InMemoryProvider.trashFolder).count == 3)
        // Undo puts them back: the engine's undo of a Trash is a move out of it.
        let undo = UndoPlanner.inverse(of: .trash(memory, []), journal: report.journal)
        #expect(!undo.isEmpty && undo.allSatisfy { $0.kind == .move })
    }

    @Test func refusesAFileSystemWithoutTrash() throws {
        let plan = try defaultPlan()
        let noTrash = FaultyProvider(base: memory, hiding: .trash)
        #expect(throws: UninstallerError.trashUnavailable) {
            try UninstallExecutor.request(for: plan, on: noTrash)
        }
    }

    @Test func anErrorMidWayIsSkippedAndReported() async throws {
        let plan = try defaultPlan()
        try await materialize(plan.items)
        let failing = try VFSPath(plan.items[1].standardizedFileURL.path)
        let faulty = FaultyProvider(base: memory, faults: [Fault(.trash, path: failing)])
        let answers = ScriptedAnswers(failures: [FailureDecision(.skip)])
        let report = try await UninstallExecutor.run(
            plan,
            on: faulty,
            submit: UninstallExecutor.direct(resolver: answers)
        )
        #expect(report.state.skipped == 1)
        #expect(report.trashed == [plan.items[0], plan.items[2]])
        #expect(report.notTrashed == [plan.items[1]])
        #expect(try await exists(plan.items[1]))
        #expect(await answers.failures.count == 1)
    }

    @Test func stoppingAfterAnErrorLeavesTheRestInPlace() async throws {
        let plan = try defaultPlan()
        try await materialize(plan.items)
        let failing = try VFSPath(plan.items[1].standardizedFileURL.path)
        let faulty = FaultyProvider(base: memory, faults: [Fault(.trash, path: failing)])
        let report = try await UninstallExecutor.run(
            plan, on: faulty, submit: UninstallExecutor.direct(resolver: ScriptedAnswers())
        )
        #expect(report.state.isCancelled)
        #expect(report.trashed == [plan.items[0]])
        #expect(report.notTrashed == [plan.items[1], plan.items[2]])
        #expect(try await exists(plan.items[2]))
    }

    @Test func cancellationMidWayReportsWhatWasTrashed() async throws {
        let plan = try defaultPlan()
        try await materialize(plan.items)
        let hanging = try VFSPath(plan.items[1].standardizedFileURL.path)
        let faulty = FaultyProvider(base: memory, faults: [Fault(.trash, path: hanging, effect: .hang)])
        let task = Task {
            try await UninstallExecutor.run(
                plan,
                on: faulty,
                submit: UninstallExecutor.direct(resolver: ScriptedAnswers())
            )
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while await faulty.callCount(.trash) < 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        task.cancel()
        let report = try await task.value
        #expect(report.state.isCancelled)
        #expect(report.trashed == [plan.items[0]])
        #expect(report.notTrashed == [plan.items[1], plan.items[2]])
        #expect(try await exists(plan.items[1]))
        #expect(try await exists(plan.items[2]))
    }
}

/// Records the requests the engine is given.
private actor RequestRecorder {
    private(set) var kinds: [OperationRequest.Kind] = []

    func record(_ request: OperationRequest) {
        kinds.append(request.kind)
    }
}
