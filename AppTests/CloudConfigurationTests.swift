import Connections
import Foundation
import Testing

/// The client ids reach Info.plist through Config/Base.xcconfig. Without Secrets.xcconfig they are
/// empty, which must read as "not set up" rather than as an id.
struct CloudConfigurationTests {
    @Test func infoPlistCarriesTheClientIDKeys() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["DualPaneGoogleClientID"] is String)
        #expect(info["DualPaneDropboxAppKey"] is String)
        let ids = CloudService.ClientIDs(infoDictionary: info)
        // Never a literal "$(…)" left over from an unexpanded build setting.
        #expect(ids.google?.hasPrefix("$(") != true)
        #expect(ids.dropbox?.hasPrefix("$(") != true)
    }
}
