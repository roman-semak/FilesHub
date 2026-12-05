import Core
import Foundation
import Testing
import VFS
import VFSTestSupport

struct UsageTests {
    @Test func addsUpNestedFilesAndCountsFolders() async throws {
        let provider = InMemoryProvider()
        let root = try VFSPath("/top")
        try await provider.makeDirectory(root)
        try await provider.makeDirectory(root.appending("a"))
        try await provider.makeDirectory(root.appending("a").appending("b"))
        try await provider.writeAll(root.appending("one"), data: Data(count: 10))
        try await provider.writeAll(root.appending("a").appending("two"), data: Data(count: 20))
        try await provider.writeAll(root.appending("a").appending("b").appending("three"), data: Data(count: 30))

        let usage = try await provider.usage(of: root)
        #expect(usage == DirectoryUsage(bytes: 60, files: 3, folders: 2))
    }

    @Test func missingRootThrows() async throws {
        await #expect(throws: VFSError.self) {
            try await InMemoryProvider().usage(of: VFSPath("/nope"))
        }
    }

    @Test func cancellationStopsTheWalk() async throws {
        let provider = InMemoryProvider()
        let root = try VFSPath("/top")
        try await provider.makeDirectory(root)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await provider.usage(of: root)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
