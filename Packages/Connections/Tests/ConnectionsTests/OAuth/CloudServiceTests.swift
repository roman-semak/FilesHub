import Foundation
import Testing
@testable import Connections

struct CloudServiceTests {
    @Test func missingOrBlankIDsHideTheService() {
        let ids = CloudService.ClientIDs(infoDictionary: ["DualPaneGoogleClientID": "  ", "DualPaneDropboxAppKey": ""])
        #expect(!ids.supports(.googleDrive))
        #expect(!ids.supports(.dropbox))
        #expect(!CloudService.ClientIDs(infoDictionary: nil).supports(.dropbox))
        #expect(!CloudService.ClientIDs(google: "x", dropbox: "y").supports(.sftp))
    }

    @Test func googleRedirectIsTheReversedClientID() throws {
        let ids = CloudService.ClientIDs(google: "1234-abc.apps.googleusercontent.com", dropbox: nil)
        let google = try #require(ids.configuration(for: .googleDrive))
        #expect(google.redirectURI.absoluteString == "com.googleusercontent.apps.1234-abc:/oauth2redirect")
        #expect(google.callbackScheme == "com.googleusercontent.apps.1234-abc")
        #expect(google.extraParameters["access_type"] == "offline")
        // Not a Google client id: refused rather than building a redirect Google won't accept.
        #expect(CloudService.google(clientID: "something-else") == nil)
    }

    @Test func dropboxUsesTheAppScheme() throws {
        let dropbox = try #require(CloudService.ClientIDs(google: nil, dropbox: "appkey").configuration(for: .dropbox))
        #expect(dropbox.redirectURI.absoluteString == "dualpane://oauth")
        #expect(dropbox.callbackScheme == "dualpane")
        #expect(dropbox.extraParameters == ["token_access_type": "offline"])
        #expect(dropbox.scopes.contains("files.content.write"))
    }
}
