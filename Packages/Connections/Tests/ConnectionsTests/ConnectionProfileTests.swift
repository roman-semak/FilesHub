import Core
import Foundation
import Testing
@testable import Connections

struct ConnectionProfileTests {
    @Test func defaultPortsFollowTheProtocol() {
        #expect(ConnectionKind.sftp.defaultPort == 22)
        #expect(ConnectionKind.ftp.defaultPort == 21)
        #expect(ConnectionKind.ftps.defaultPort == 21)
        #expect(ConnectionKind.ftpsImplicit.defaultPort == 990)
        let profile = ConnectionProfile(name: "x", kind: .ftpsImplicit, host: "h")
        #expect(profile.effectivePort == 990)
    }

    @Test func providerIDHasNoHostOrUser() throws {
        let id = try #require(UUID(uuidString: "6F1C6B1E-0000-4000-8000-000000000001"))
        let profile = ConnectionProfile(id: id, name: "Prod", kind: .sftp, host: "secret-host.example", user: "admin")
        #expect(profile.providerID == ProviderID("sftp:6F1C6B1E-0000-4000-8000-000000000001"))
        #expect(!profile.providerID.rawValue.contains("secret-host"))
        #expect(!profile.providerID.rawValue.contains("admin"))
    }

    @Test func displayAddress() {
        #expect(ConnectionProfile(name: "a", kind: .sftp, host: "example.com", user: "roman").displayAddress
            == "sftp://roman@example.com")
        #expect(ConnectionProfile(name: "a", kind: .ftps, host: "example.com", port: 2121).displayAddress
            == "ftps://example.com:2121")
        #expect(ConnectionProfile(name: "a", kind: .sftp, host: "::1", port: 22).displayAddress == "sftp://[::1]:22")
        #expect(ConnectionProfile(name: "a", kind: .webdavs, host: "dav.example.com", user: "r").displayAddress
            == "https://r@dav.example.com")
        #expect(ConnectionProfile(name: "a", kind: .smb, host: "nas", share: "Public")
            .displayAddress == "smb://nas/Public")
        #expect(ConnectionProfile(name: "a", kind: .s3, host: "", bucket: "b").displayAddress
            == "s3://s3.amazonaws.com/b")
        #expect(ConnectionProfile(name: "a", kind: .s3, host: "", endpoint: "http://127.0.0.1:9000").displayAddress
            == "s3://127.0.0.1")
        #expect(ConnectionProfile(name: "a", kind: .dropbox, host: "", user: "me@example.com", auth: .oauth)
            .displayAddress == "dropbox://me@example.com")
    }

    @Test func s3DisplayAddressHasNoKeyID() {
        let profile = ConnectionProfile(name: "a", kind: .s3, host: "", user: "AKIAEXAMPLE", auth: .accessKey)
        #expect(!profile.displayAddress.contains("AKIA"))
    }

    @Test func codableRoundTrip() throws {
        let profiles = [
            ConnectionProfile(name: "a", kind: .sftp, host: "h", auth: .privateKey(path: "~/.ssh/id_ed25519")),
            ConnectionProfile(name: "b", kind: .ftpsImplicit, host: "h", port: 990, user: "u", startPath: "/www"),
            ConnectionProfile(name: "c", kind: .sftp, host: "alias", auth: .sshConfig),
            ConnectionProfile(
                name: "d", kind: .s3, host: "", user: "AKIA", auth: .accessKey,
                endpoint: "https://r2.example.com", region: "auto", bucket: "b", pathStyle: true
            ),
            ConnectionProfile(name: "e", kind: .smb, host: "nas", user: "r", share: "Public"),
            ConnectionProfile(name: "f", kind: .googleDrive, host: "", user: "me@example.com", auth: .oauth),
        ]
        let data = try JSONEncoder().encode(profiles)
        #expect(try JSONDecoder().decode([ConnectionProfile].self, from: data) == profiles)
    }

    @Test func kindsKeepTheirStoredNames() {
        // The raw values are written to connections.json; renaming a case must not change them.
        #expect(ConnectionKind.allCases.map(\.rawValue) == [
            "sftp", "ftp", "ftps", "ftps-implicit", "s3", "webdav", "webdavs", "smb", "gdrive", "dropbox",
        ])
    }

    @Test func secretKeyAccountHasNoHost() throws {
        let id = try #require(UUID(uuidString: "6F1C6B1E-0000-4000-8000-000000000001"))
        #expect(SecretKey(profileID: id, kind: .passphrase)
            .account == "6F1C6B1E-0000-4000-8000-000000000001/passphrase")
    }
}
