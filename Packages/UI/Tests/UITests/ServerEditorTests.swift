import Connections
import ConnectionsTestSupport
import Foundation
import Testing
@testable import UI

/// Cloud sign-in without a browser: records calls and answers what the test says.
@MainActor
final class FakeCloudAccounts: CloudAccounts {
    var configured: Set<ConnectionKind>
    var signInError: (any Error)?
    private(set) var signedIn: Set<UUID> = []
    private(set) var signInCount = 0

    init(configured: Set<ConnectionKind>) {
        self.configured = configured
    }

    func isConfigured(_ kind: ConnectionKind) -> Bool {
        configured.contains(kind)
    }

    func isSignedIn(_ profile: ConnectionProfile) async -> Bool {
        signedIn.contains(profile.id)
    }

    func signIn(_ profile: ConnectionProfile) async throws {
        signInCount += 1
        if let signInError {
            throw signInError
        }
        signedIn.insert(profile.id)
    }

    func signOut(_ profile: ConnectionProfile) async throws {
        signedIn.remove(profile.id)
    }
}

@MainActor
struct ServerEditorTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "dp-editor-\(UUID().uuidString)")

    private struct Fixture {
        let servers: ServersModel
        let connector: FakeServerConnector
        let secrets: InMemorySecretStore
        let cloud: FakeCloudAccounts
    }

    private func makeServers(cloudKinds: Set<ConnectionKind> = [.googleDrive, .dropbox]) -> Fixture {
        let connector = FakeServerConnector()
        let secrets = InMemorySecretStore()
        let cloud = FakeCloudAccounts(configured: cloudKinds)
        let servers = ServersModel(
            store: ConnectionStore(fileURL: folder.appending(path: "connections.json")),
            secrets: secrets, connector: connector, cloud: cloud
        )
        return Fixture(servers: servers, connector: connector, secrets: secrets, cloud: cloud)
    }

    private func editor(_ kind: ConnectionKind, in fixture: Fixture) -> ServerEditorModel {
        let model = ServerEditorModel(
            servers: fixture.servers, profile: ConnectionProfile(name: "", kind: .sftp, host: ""), isNew: true
        )
        model.setKind(kind)
        return model
    }

    // MARK: Fields

    @Test func eachKindShowsOnlyItsFields() {
        typealias Field = ServerEditorModel.Field
        let fields = { (kind: ConnectionKind, auth: AuthMethod.Kind) in
            ServerEditorModel.fields(for: kind, auth: auth)
        }
        #expect(fields(.s3, .accessKey) == [
            .endpoint, .region, .bucket, .pathStyle, .user, .secretAccessKey, .startPath,
        ])
        #expect(fields(.webdav, .password) == [.host, .port, .user, .password, .startPath])
        #expect(fields(.webdavs, .password) == fields(.webdav, .password))
        #expect(fields(.smb, .password) == [.host, .share, .user, .password, .startPath])
        #expect(fields(.googleDrive, .oauth) == [.signIn, .startPath])
        #expect(fields(.dropbox, .oauth) == [.signIn, .startPath])
        #expect(fields(.sftp, .password) == [.host, .port, .user, .authMethod, .password, .startPath])
        #expect(!fields(.sftp, .privateKey).contains(.password), "a key file has no password field")
        for kind in ConnectionKind.allCases where kind.isCloud {
            let shown = Set(fields(kind, .oauth))
            #expect(shown.isDisjoint(with: [Field.host, .user, .password, .port]), "\(kind)")
        }
    }

    @Test func switchingKindsResetsTheLoginAndDropsForeignFields() {
        let fixture = makeServers()
        let model = editor(.sftp, in: fixture)
        model.draft.host = "example.com"
        model.draft.user = "roman"
        model.portText = "2222"
        model.setKind(.dropbox)
        #expect(model.draft.auth == .oauth)
        let cloud = model.profile
        #expect(cloud.host.isEmpty && cloud.user == nil && cloud.port == nil)
        #expect(cloud.name == "Dropbox", "an unnamed cloud server is named after the service")

        model.setKind(.s3)
        #expect(model.draft.auth == .accessKey)
        model.draft.bucket = "photos"
        #expect(model.profile.host.isEmpty && model.profile.port == nil)
        #expect(model.profile.name == "photos")

        model.setKind(.smb)
        model.draft.share = " Public "
        #expect(model.draft.auth == .password)
        #expect(model.profile.share == "Public")
        #expect(model.profile.bucket == nil, "S3 fields don't stick to an SMB server")
        #expect(model.profile.name == "example.com")
    }

    // MARK: Validation

    private func text(_ issue: ProfileIssue) -> String {
        issue.errorDescription ?? ""
    }

    @Test func validationPerKind() {
        let fixture = makeServers()
        let s3 = editor(.s3, in: fixture)
        #expect(s3.problems == [text(.missingAccessKeyID)])
        s3.draft.user = "AKIA123"
        #expect(s3.canSave, "endpoint and bucket are optional: AWS, every bucket")
        s3.draft.endpoint = "ftp://minio.local"
        s3.draft.bucket = "Bad_Bucket"
        #expect(s3.problems == [text(.invalidEndpoint), text(.invalidBucket)])
        s3.draft.endpoint = "https://minio.local:9000"
        s3.draft.bucket = "good-bucket"
        #expect(s3.canSave)

        let smb = editor(.smb, in: fixture)
        smb.draft.host = "nas.local"
        #expect(smb.problems == [text(.missingShare)])
        smb.draft.share = "Public"
        #expect(smb.canSave)

        let webDAV = editor(.webdavs, in: fixture)
        #expect(webDAV.problems == [text(.missingHost)])
        webDAV.draft.host = "dav.example.com"
        webDAV.portText = "abc"
        #expect(!webDAV.canSave, "a port that isn't a number is refused")
        webDAV.portText = "70000"
        #expect(webDAV.problems == [text(.invalidPort)])
        webDAV.portText = "8443"
        #expect(webDAV.canSave)

        #expect(editor(.dropbox, in: fixture).canSave, "a cloud server needs nothing typed")
    }

    // MARK: Cloud kinds

    @Test func cloudKindsWithoutAClientIDAreHiddenFromNewServers() {
        #expect(makeServers(cloudKinds: [.dropbox]).servers.newServerKinds.contains(.dropbox))
        #expect(!makeServers(cloudKinds: [.dropbox]).servers.newServerKinds.contains(.googleDrive))
        let none = makeServers(cloudKinds: []).servers
        #expect(none.newServerKinds.allSatisfy { !$0.isCloud })
        #expect(none.newServerKinds.contains(.s3) && none.newServerKinds.contains(.smb))
    }

    @Test func aSavedServerOfAnUnconfiguredServiceStillOpensInTheEditor() {
        let fixture = makeServers(cloudKinds: [])
        let saved = ConnectionProfile(name: "Drive", kind: .googleDrive, host: "", auth: .oauth)
        let model = ServerEditorModel(servers: fixture.servers, profile: saved, isNew: false)
        #expect(model.kinds.last == .googleDrive, "its kind stays selectable")
        #expect(model.isUnconfiguredCloud)
        #expect(!model.canSignIn && !model.canTest)
        #expect(model.canSave, "it can still be renamed")
        #expect(SidebarView.accessibilityLabel(saved, configured: false).hasPrefix("Drive, Google Drive, "))
    }

    @Test func signInStates() async {
        let fixture = makeServers()
        let model = editor(.dropbox, in: fixture)
        await model.refreshSavedState()
        #expect(model.signInState == .signedOut)
        #expect(model.signInTitle == "Sign in with Dropbox")

        await model.signIn()
        #expect(model.signInState == .signedIn)
        #expect(fixture.connector.closed == [model.draft.id], "a live connection picks up the new account")

        await model.signOut()
        #expect(model.signInState == .signedOut)

        fixture.cloud.signInError = OAuthError.cancelled
        await model.signIn()
        #expect(model.signInState == .signedOut, "closing the browser is not an error")

        fixture.cloud.signInError = OAuthError.service(code: "invalid_client", description: nil)
        await model.signIn()
        guard case .failed = model.signInState else {
            Issue.record("expected a failure, got \(model.signInState)")
            return
        }
        #expect(fixture.cloud.signInCount == 3)
    }

    // MARK: Secrets

    @Test func typedSecretsGoToTheKeychainOnly() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = makeServers()
        let s3 = editor(.s3, in: fixture)
        s3.draft.user = "AKIA123"
        s3.secret = "s3cr3t"
        #expect(await s3.save())
        let key = SecretKey(profileID: s3.draft.id, kind: .secretAccessKey)
        #expect(await fixture.secrets.all == [key: "s3cr3t"])
        let file = try String(contentsOf: folder.appending(path: "connections.json"), encoding: .utf8)
        #expect(!file.contains("s3cr3t"))

        let reopened = ServerEditorModel(servers: fixture.servers, profile: s3.profile, isNew: false)
        await reopened.refreshSavedState()
        #expect(reopened.hasSavedSecret)

        let smb = editor(.smb, in: fixture)
        smb.draft.host = "nas"
        smb.draft.share = "Public"
        smb.secret = "pw"
        await smb.test()
        #expect(smb.testState == .succeeded)
        #expect(await fixture.secrets.all[SecretKey(profileID: smb.draft.id, kind: .password)] == "pw")
        await smb.cancel()
        #expect(await fixture.secrets.all == [key: "s3cr3t"], "a cancelled new server leaves no secret behind")
    }

    @Test func cancellingANewCloudServerForgetsItsSignIn() async throws {
        let fixture = makeServers()
        let model = editor(.googleDrive, in: fixture)
        let token = SecretKey(profileID: model.draft.id, kind: .oauthToken)
        try await fixture.secrets.setSecret("refresh", for: token)
        await model.cancel()
        #expect(await fixture.secrets.all.isEmpty)
    }

    // MARK: Sidebar

    @Test func sidebarIconsPerKind() {
        #expect(ConnectionKind.googleDrive.systemImage == "cloud")
        #expect(ConnectionKind.dropbox.systemImage == "cloud")
        #expect(ConnectionKind.smb.systemImage == "externaldrive.connected.to.line.below")
        #expect(ConnectionKind.s3.systemImage == "server.rack")
        #expect(ConnectionKind.sftp.systemImage == "server.rack")
        let profile = ConnectionProfile(name: "Files", kind: .dropbox, host: "")
        #expect(SidebarView.accessibilityLabel(profile, configured: true) == "Files, Dropbox")
    }
}
