import Core
import Testing
@testable import UI

@MainActor
struct SidebarTests {
    @Test func recentsAreMostRecentFirstWithoutDuplicatesAndBounded() throws {
        let sidebar = SidebarModel()
        for index in 0 ..< 15 {
            try sidebar.noteVisit(VFSPath("/f\(index)"))
        }
        try sidebar.noteVisit(VFSPath("/f10"))
        #expect(sidebar.recents.count == SidebarModel.recentLimit)
        #expect(sidebar.recents.first?.string == "/f10")
        #expect(sidebar.recents.filter { $0.string == "/f10" }.count == 1)
        #expect(sidebar.recents.last?.string == "/f5", "f0…f4 fell off; f10 moved up, so f5 is last")
    }

    @Test func panesAndTheirTabsFeedRecentsAndOpenUsesActivePane() async throws {
        let provider = ScriptedProvider()
        try await provider.makeFolder("/a")
        try await provider.makeFolder("/b")
        let model = DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: .root),
            right: PaneViewModel(provider: provider, path: .root)
        )
        model.start()
        // Let the initial loads of "/" finish first, so they can't land in Recent later.
        await model.left.settle()
        await model.right.settle()
        model.activate(.right)
        try model.open(VFSPath("/a"))
        #expect(model.right.path.string == "/a")
        #expect(model.left.path.isRoot)

        await model.right.settle()

        model.perform(.newTab, from: .right)
        try model.right.navigate(to: VFSPath("/b"))
        await model.right.settle()
        try model.left.navigate(to: VFSPath("/missing"))
        await model.left.settle()
        #expect(
            model.sidebar.recents.map(\.string).prefix(2) == ["/b", "/a"],
            "failed folders aren't recent: \(model.sidebar.recents)"
        )
    }
}
