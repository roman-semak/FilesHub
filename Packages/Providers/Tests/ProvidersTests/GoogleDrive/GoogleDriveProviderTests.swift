import Connections
import ConnectionsTestSupport
import Core
import Foundation
import os
import Testing
import VFS
import VFSContract
@testable import Providers

/// A Google Drive provider on a ``FakeGoogleDrive``, already signed in (a refresh token is saved).
struct GoogleDriveSetup {
    let fake = FakeGoogleDrive()
    let profile = ConnectionProfile(name: "drive", kind: .googleDrive, host: "", auth: .oauth)
    let secrets = InMemorySecretStore()
    let sleeps = OSAllocatedUnfairLock(initialState: [Duration]())

    func provider(
        chunkSize: Int = 1024, pageSize: Int = 3, maxRetries: Int = 3, signedIn: Bool = true,
        browser: (any OAuthBrowser)? = nil,
        sleep: (@Sendable (Duration) async throws -> Void)? = nil
    ) async throws -> GoogleDriveProvider {
        if signedIn {
            try await secrets.setSecret("refresh-1", for: SecretKey(profileID: profile.id, kind: .oauthToken))
        }
        let sleeps = sleeps
        let context = GoogleDriveConnectionContext(
            oauth: oauthConfiguration, secrets: secrets, browser: browser, http: fake.stub.session,
            endpoints: fake.endpoints,
            tuning: .unchecked(pageSize: pageSize, chunkSize: chunkSize, maxRetries: maxRetries),
            sleep: sleep ?? { duration in sleeps.withLock { $0.append(duration) } }
        )
        return GoogleDriveProvider(profile: profile, context: context)
    }

    var oauthConfiguration: OAuthConfiguration {
        OAuthConfiguration(
            authorizationEndpoint: fake.stub.url("/auth"), tokenEndpoint: fake.stub.url("/token"),
            clientID: "client.apps.googleusercontent.com",
            redirectURI: URL(string: "com.googleusercontent.apps.client:/oauth2redirect") ?? fake.stub.url("/"),
            scopes: ["https://www.googleapis.com/auth/drive"]
        )
    }
}

/// Signs in by answering with a code for whatever `state` the sign-in page was opened with.
private struct ConsentingBrowser: OAuthBrowser {
    func authorize(_ url: URL, callbackScheme: String) async throws -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(callbackScheme):/oauth2redirect?code=the-code&state=\(state)") ?? url
    }
}

/// Expects `body` to throw `VFSError.underlying` carrying `expected`.
func expectDriveError(
    _ expected: GoogleDriveError, sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () async throws -> Void
) async {
    await #expect(sourceLocation: sourceLocation) {
        try await body()
    } throws: { error in
        guard case let VFSError.underlying(_, underlying) = error else { return false }
        return underlying as? GoogleDriveError == expected
    }
}

struct GoogleDriveProviderTests {
    private let setup = GoogleDriveSetup()

    private func path(_ string: String) throws -> VFSPath {
        try VFSPath(string)
    }

    // MARK: Contract

    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        // 64 KiB chunks: the contract's 300 KiB files go through several chunks and ranged reads.
        let provider = try await setup.provider(chunkSize: 64 * 1024, pageSize: 100)
        let scratch = try path("/Scratch")
        try await provider.makeDirectory(scratch)
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: scratch)
        #expect(outcome == .passed, "\(outcome)")
    }

    // MARK: Signing in

    @Test func connectSignsInWhenNoTokenIsSaved() async throws {
        let provider = try await setup.provider(signedIn: false, browser: ConsentingBrowser())
        #expect(try await provider.connect() == .root)
        let saved = try await setup.secrets.secret(for: SecretKey(profileID: setup.profile.id, kind: .oauthToken))
        #expect(saved == "refresh-new")
        #expect(setup.fake.calls == ["token", "about"])
    }

    @Test func connectWithoutBrowserOrTokenAsksToSignIn() async throws {
        let provider = try await setup.provider(signedIn: false)
        await #expect(throws: OAuthError.reauthorizationRequired) { try await provider.connect() }
    }

    @Test func expiredTokenIsRefreshedAndTheCallRetried() async throws {
        let provider = try await setup.provider()
        _ = try await provider.connect()
        setup.fake.revokeAccessToken()
        try await provider.makeDirectory(path("/After"))
        #expect(setup.fake.calls.filter { $0 == "token" }.count == 2)
        #expect(setup.fake.exists("/After"))
    }

    // MARK: Rate limits

    @Test func rateLimitedCallsWaitAndRetry() async throws {
        let provider = try await setup.provider()
        setup.fake.failNext(
            "files.list",
            StubResponse(status: 429, headers: ["Retry-After": "7"]),
            FakeDriveState.error(403, "userRateLimitExceeded", "User rate limit exceeded"),
            FakeDriveState.error(403, "rateLimitExceeded", "Rate limit exceeded")
        )
        try await provider.makeDirectory(path("/A"))
        #expect(try await provider.listAll(.root).map(\.name) == ["A"])
        #expect(setup.sleeps.withLock { $0 } == [.seconds(7), .seconds(2), .seconds(4)])
    }

    @Test func givesUpAfterTheLastRetry() async throws {
        let provider = try await setup.provider(maxRetries: 2)
        let busy = StubResponse(status: 429, headers: ["Retry-After": "1"])
        setup.fake.failNext("files.list", busy, busy, busy)
        await #expect {
            _ = try await provider.listAll(.root)
        } throws: { error in
            guard case let VFSError.underlying(_, underlying) = error else { return false }
            return underlying is RemoteError
        }
        #expect(setup.sleeps.withLock { $0 }.count == 2)
    }

    @Test func otherErrorsAreNotRetried() async throws {
        let provider = try await setup.provider()
        setup.fake.failNext("files.create", StubResponse(status: 500))
        await #expect(throws: VFSError.self) { try await provider.makeDirectory(path("/A")) }
        setup.fake.failNext("files.create", FakeDriveState.error(403, "insufficientFilePermissions", "No"))
        await expectVFSError("permissionDenied") { try await provider.makeDirectory(path("/B")) }
        #expect(setup.fake.calls.filter { $0 == "files.create" }.count == 2)
        #expect(setup.sleeps.withLock { $0 }.isEmpty)
    }

    // MARK: Listing and reading

    @Test func listingFollowsPageTokens() async throws {
        let provider = try await setup.provider(pageSize: 2)
        for name in ["e", "c", "a", "d", "b"] {
            setup.fake.put("/F/\(name)", Data(name.utf8))
        }
        var batches: [[String]] = []
        for try await batch in try provider.list(path("/F")) {
            batches.append(batch.map(\.name))
        }
        #expect(batches == [["a", "b"], ["c", "d"], ["e"]])
        let tokens = setup.fake.listQueries.suffix(3).map { $0["pageToken"] }
        #expect(tokens == [nil, "2", "4"])
        #expect(setup.fake.listQueries.allSatisfy { $0["q"]?.hasSuffix("in parents and trashed = false") == true })
    }

    @Test func pathsResolveThroughCachedListings() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/A/B/f.txt", Data("x".utf8))
        _ = try await provider.stat(path("/A/B/f.txt"))
        _ = try await provider.stat(path("/A/B"))
        // One listing per folder on the way (root, A, B), then served from the cache.
        #expect(setup.fake.calls.filter { $0 == "files.list" }.count == 3)
    }

    @Test func rangedReadsAreChunked() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.put("/f.txt", Data("0123456789".utf8))
        #expect(try await provider.readAll(path("/f.txt"), range: 1 ..< 9) == Data("12345678".utf8))
        // Both chunks come from the head revision, not from "whatever the file is now".
        #expect(setup.fake.calls.filter { $0 == "revisions.media" }.count == 2)
        #expect(!setup.fake.calls.contains("files.media"))
    }

    @Test func readKeepsToTheRevisionItStartedWith() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.put("/f.txt", Data("old content!".utf8))
        // Another device saves a new version right after the first chunk was sent.
        setup.fake.afterNext("revisions.media") { $0.replace("/f.txt", Data("NEW CONTENT!".utf8)) }
        #expect(try await provider.readAll(path("/f.txt")) == Data("old content!".utf8))
        // The next read starts on the new head revision.
        #expect(try await provider.readAll(path("/f.txt")) == Data("NEW CONTENT!".utf8))
    }

    @Test func readFailsWhenItsRevisionIsPrunedMidway() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.put("/f.txt", Data("old content!".utf8))
        setup.fake.afterNext("revisions.media") { state in
            state.replace("/f.txt", Data("NEW CONTENT!".utf8))
            state.pruneRevisions("/f.txt")
        }
        let received = OSAllocatedUnfairLock(initialState: Data())
        await expectDriveError(.changedWhileReading("f.txt")) {
            for try await chunk in try provider.read(path("/f.txt"), range: nil) {
                received.withLock { $0.append(chunk) }
            }
        }
        // Never a mix of old and new bytes: only what came from the old revision.
        #expect(received.withLock { $0 } == Data("old ".utf8))
    }

    @Test func readOfAFileDeletedMidwayIsNotFound() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        let id = setup.fake.put("/f.txt", Data("old content!".utf8))
        setup.fake.afterNext("revisions.media") { $0.items[id] = nil }
        await expectVFSError("notFound") { _ = try await provider.readAll(path("/f.txt")) }
    }

    @Test func readingAFolderOrTheRootThrows() async throws {
        let provider = try await setup.provider()
        try await provider.makeDirectory(path("/D"))
        for target in try [path("/D"), VFSPath.root] {
            await expectVFSError("isADirectory") { _ = try await provider.readAll(target) }
        }
    }

    @Test func itemDeletedElsewhereIsReportedAndForgotten() async throws {
        let provider = try await setup.provider()
        let id = setup.fake.put("/f.txt", Data("x".utf8))
        _ = try await provider.stat(path("/f.txt"))
        setup.fake.failNext("files.get", FakeDriveState.notFound(id))
        await expectVFSError("notFound") { _ = try await provider.readAll(path("/f.txt")) }
        // The stale listing was dropped, so the next lookup lists the root again.
        let lists = setup.fake.calls.filter { $0 == "files.list" }.count
        _ = try await provider.stat(path("/f.txt"))
        #expect(setup.fake.calls.filter { $0 == "files.list" }.count == lists + 1)
    }

    // MARK: Trash, delete, copy

    @Test func trashUsesDriveTrash() async throws {
        let provider = try await setup.provider()
        let id = setup.fake.put("/f.txt", Data("x".utf8))
        #expect(try await provider.trash(path("/f.txt")) == nil)
        #expect(setup.fake.item(id: id)?.trashed == true)
        await expectVFSError("notFound") { _ = try await provider.stat(path("/f.txt")) }
        #expect(try await provider.listAll(.root).isEmpty)
    }

    @Test func deleteIsPermanent() async throws {
        let provider = try await setup.provider()
        let id = setup.fake.put("/D/f.txt", Data("x".utf8))
        await expectVFSError("directoryNotEmpty") { try await provider.delete(path("/D"), recursive: false) }
        try await provider.delete(path("/D"), recursive: true)
        #expect(setup.fake.item(id: id) == nil)
    }

    @Test func overwritingCopyGoesThroughADpart() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        try await provider.copy(path("/src.txt"), to: path("/dst.txt"), options: WriteOptions(overwrite: true)) { _ in }
        #expect(setup.fake.content("/dst.txt") == Data("new".utf8))
        #expect(setup.fake.names(in: "/") == ["dst.txt", "src.txt"])
        #expect(try await provider.readAll(path("/dst.txt")) == Data("new".utf8))
    }

    @Test func failedDeleteOfTheOldFileDropsTheCopy() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        setup.fake.failNext("files.delete", StubResponse(status: 500))
        await #expect(throws: VFSError.self) {
            try await provider
                .copy(path("/src.txt"), to: path("/dst.txt"), options: WriteOptions(overwrite: true)) { _ in }
        }
        #expect(setup.fake.content("/dst.txt") == Data("old".utf8))
        #expect(setup.fake.names(in: "/") == ["dst.txt", "src.txt"])
    }

    @Test func failedRenameKeepsTheDpart() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        setup.fake.failNext("files.update", StubResponse(status: 500))
        await #expect(throws: VFSError.self) {
            try await provider
                .copy(path("/src.txt"), to: path("/dst.txt"), options: WriteOptions(overwrite: true)) { _ in }
        }
        // The new content is never lost: it waits under the temp name.
        #expect(setup.fake.content("/.dst.txt.dpart") == Data("new".utf8))
    }
}
