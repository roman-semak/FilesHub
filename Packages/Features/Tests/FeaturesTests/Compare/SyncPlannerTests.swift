import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import Features

struct SyncPlannerTests {
    let fixture: CompareFixture

    /// One entry of every kind: left-only file and folder, right-only file and folder, newer on
    /// each side, changed on both sides with the same date, a type clash and an equal file.
    init() async throws {
        fixture = try await CompareFixture()
        try await fixture.put("newL.txt", "n", on: .left)
        try await fixture.put("dirL/a.txt", "n", on: .left)
        try await fixture.put("newR.txt", "n", on: .right)
        try await fixture.put("dirR/a.txt", "n", on: .right)
        try await fixture.put("sub/leftNewer.txt", "new", age: 60, on: .left)
        try await fixture.put("sub/leftNewer.txt", "old", age: 0, on: .right)
        try await fixture.put("sub/rightNewer.txt", "old", age: 0, on: .left)
        try await fixture.put("sub/rightNewer.txt", "new", age: 60, on: .right)
        try await fixture.put("both.txt", "left edit", on: .left)
        try await fixture.put("both.txt", "right", on: .right)
        try await fixture.put("clash", "file", on: .left)
        try await fixture.put("clash/", on: .right)
        try await fixture.putBoth("same.txt", "s")
    }

    @Test func updateCopiesNewAndNewerOnly() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .update)
        #expect(plan.lines == ["copy L dirL", "copy L newL.txt", "replace L sub/leftNewer.txt"])
        #expect(Set(plan.conflicts.map(\.reason)) == [.bothChanged, .typeMismatch])
        #expect(plan.actions.allSatisfy { !$0.isDeletion })
        let reverse = try await SyncPlanner.plan(fixture.compare(), mode: .update, direction: .rightToLeft)
        #expect(reverse.lines == ["copy R dirR", "copy R newR.txt", "replace R sub/rightNewer.txt"])
    }

    @Test func mirrorDeletesOnlyExtrasOnTheDestination() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        #expect(plan.lines == [
            "replace L both.txt", "copy L dirL", "copy L newL.txt", "replace L sub/leftNewer.txt",
            "replace! L sub/rightNewer.txt", "trash R dirR", "trash R newR.txt",
        ])
        #expect(plan.conflicts.map(\.reason) == [.typeMismatch])
        #expect(plan.actions.filter(\.isDeletion).allSatisfy { $0.side == .right })
        #expect(plan.totals.trash == 2)
        #expect(!plan.hasPermanentDeletions)
    }

    @Test func mirrorWithoutTrashFlagsPermanentDeletion() async throws {
        let noTrash = FaultyProvider(base: fixture.rightDisk, hiding: .trash)
        let result = try await FolderComparer().compare(fixture.left, Location(noTrash, fixture.rightRoot))
        let plan = SyncPlanner.plan(result, mode: .mirror)
        #expect(plan.lines.filter { $0.hasPrefix("delete") } == ["delete R dirR", "delete R newR.txt"])
        #expect(plan.hasPermanentDeletions)
        #expect(plan.totals.permanentDeletions == 2)
    }

    @Test func twoWayNeverDeletesAndListsConflicts() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .twoWay)
        #expect(plan.lines == [
            "copy L dirL", "copy R dirR", "copy L newL.txt", "copy R newR.txt",
            "replace L sub/leftNewer.txt", "replace R sub/rightNewer.txt",
        ])
        #expect(plan.actions.allSatisfy { !$0.isDeletion })
        #expect(plan.conflicts.map(\.path.description) == ["both.txt", "clash"])
    }

    @Test func copiesTargetTheMatchingFolderOnTheOtherSide() async throws {
        let plan = try await SyncPlanner.plan(fixture.compare(), mode: .twoWay)
        let rightNewer = try #require(plan.actions.first { $0.path.description == "sub/rightNewer.txt" })
        let leftSub = try fixture.leftRoot.appending("sub")
        let rightFile = try fixture.rightRoot.appending("sub").appending("rightNewer.txt")
        #expect(rightNewer.destinationFolder == leftSub)
        #expect(rightNewer.item.path == rightFile)
    }

    @Test func excludedActionsDropOutOfTotals() async throws {
        var plan = try await SyncPlanner.plan(fixture.compare(), mode: .mirror)
        plan.setIncluded(false, for: [RelativePath(["dirR"]), RelativePath(["both.txt"])])
        #expect(plan.includedActions.count == plan.actions.count - 2)
        #expect(plan.totals.trash == 1)
        #expect(plan.totals.copies == 4)
        plan.setIncluded(true, for: [RelativePath(["dirR"])])
        #expect(plan.totals.trash == 2)
    }

    @Test func equalTreesNeedNothing() async throws {
        let fresh = try await CompareFixture()
        try await fresh.putBoth("a/b.txt", "x")
        for mode in SyncMode.allCases {
            let plan = try await SyncPlanner.plan(fresh.compare(), mode: mode)
            #expect(plan.actions.isEmpty)
            #expect(plan.conflicts.isEmpty)
        }
    }
}
