import Providers
import Testing

struct ProviderKindTests {
    @Test func localAndArchiveAreNotRemote() {
        #expect(ProviderKind.allCases.filter { !$0.isRemote } == [.local, .archive])
    }
}
