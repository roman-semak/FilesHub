import Core
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport

@Suite struct ConflictPolicyTests {
    @Test func onlyOverwritingPoliciesAreDestructive() {
        #expect(ConflictPolicy.allCases.filter(\.isDestructive) == [.overwrite, .overwriteIfNewer])
    }

    @Test func testSupportProviderIsAvailableToOperations() async throws {
        let provider = InMemoryProvider()
        try await provider.writeAll(VFSPath("/a"), data: Data("x".utf8))
        #expect(try await provider.listAll(.root).map(\.name) == ["a"])
    }
}
