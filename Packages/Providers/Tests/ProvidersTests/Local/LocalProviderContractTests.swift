import Core
import Providers
import Testing
import VFS
import VFSContract

struct LocalProviderContractTests {
    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        // A small batch size makes the 250-entry case span several batches.
        let provider = LocalProvider(batchSize: 16, chunkSize: 4096)
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: temp.path)
        #expect(outcome == .passed, "LocalProvider supports every contract capability")
    }
}
