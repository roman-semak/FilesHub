import Core
import Foundation
import Testing
import VFS
import VFSContract
@testable import Plugins

/// The shared provider contract (CLAUDE.md: every provider runs it) against the example provider
/// plugin from `docs/plugins/example-provider`, on a fake HTTP layer. No real network.
struct JSProviderContractTests {
    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        let api = FakeFilesAPI()
        let scratch = try VFSPath("/scratch")
        try await api.files.makeDirectory(scratch)
        let (provider, _) = try await ProviderFixture.example(api: api)
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: scratch)
        let unsupported: ProviderCapabilities = [.trash, .nativeCopy]
        if case let .skipped(missing) = outcome {
            #expect(unsupported.isSuperset(of: missing), "only Trash and native copy are unsupported")
        }
    }

    @Test func capabilitiesFollowTheScript() async throws {
        let (provider, _) = try await ProviderFixture.example(api: FakeFilesAPI())
        #expect(provider.capabilities == [.randomAccess, .write, .makeDirectory, .move, .delete])
        #expect(provider.id == ProviderID("plugin:example-provider/files"))
        #expect(provider.watch(.root) == nil)
    }
}
