import Connections
import ConnectionsTestSupport
import Core
import Foundation
import os
import Testing
import VFS
import VFSContract
@testable import Providers

/// A Dropbox provider on a ``FakeDropbox``, already signed in (a refresh token is saved).
struct DropboxSetup {
    let fake = FakeDropbox()
    let profile = ConnectionProfile(name: "dropbox", kind: .dropbox, host: "", auth: .oauth)
    let secrets = InMemorySecretStore()
    let sleeps = OSAllocatedUnfairLock(initialState: [Duration]())

    func provider(
        chunkSize: Int = 1024, listLimit: Int = 3, maxRetries: Int = 3, signedIn: Bool = true,
        browser: (any OAuthBrowser)? = nil,
        sleep: (@Sendable (Duration) async throws -> Void)? = nil
    ) async throws -> DropboxProvider {
        if signedIn {
            try await secrets.setSecret("refresh-1", for: SecretKey(profileID: profile.id, kind: .oauthToken))
        }
        let sleeps = sleeps
        let context = DropboxConnectionContext(
            oauth: oauthConfiguration, secrets: secrets, browser: browser, http: fake.stub.session,
            endpoints: fake.endpoints,
            tuning: .unchecked(listLimit: listLimit, chunkSize: chunkSize, maxRetries: maxRetries),
            sleep: sleep ?? { duration in sleeps.withLock { $0.append(duration) } }
        )
        return DropboxProvider(profile: profile, context: context)
    }

    var oauthConfiguration: OAuthConfiguration {
        OAuthConfiguration(
            authorizationEndpoint: fake.stub.url("/oauth2/authorize"), tokenEndpoint: fake.stub.url("/oauth2/token"),
            clientID: "app-key", redirectURI: URL(string: "dualpane://oauth") ?? fake.stub.url("/"),
            scopes: ["files.content.write"]
        )
    }
}

/// Signs in by answering with a code for whatever `state` the sign-in page was opened with.
private struct ApprovingBrowser: OAuthBrowser {
    func authorize(_ url: URL, callbackScheme: String) async throws -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(callbackScheme)://oauth?code=the-code&state=\(state)") ?? url
    }
}

/// Expects `body` to throw the ``VFSError`` case named `name` (VFSError isn't Equatable).
func expectVFSError(
    _ name: String, sourceLocation: SourceLocation = #_sourceLocation, _ body: () async throws -> Void
) async {
    await #expect(sourceLocation: sourceLocation) {
        try await body()
    } throws: { error in
        guard let error = error as? VFSError else { return false }
        return (Mirror(reflecting: error).children.first?.label ?? "\(error)") == name
    }
}

struct DropboxProviderTests {
    private let setup = DropboxSetup()

    private func path(_ string: String) throws -> VFSPath {
        try VFSPath(string)
    }

    private func upload(
        _ provider: DropboxProvider,
        _ path: VFSPath,
        _ data: Data,
        overwrite: Bool = false
    ) async throws {
        let writer = try await provider.write(path, options: WriteOptions(overwrite: overwrite))
        try await writer.write(data)
        try await writer.commit()
    }

    private func readAll(_ provider: DropboxProvider, _ path: VFSPath) async throws -> Data {
        var data = Data()
        for try await chunk in provider.read(path, range: nil) {
            data.append(chunk)
        }
        return data
    }

    // MARK: Contract

    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        // 64 KiB chunks: the contract's 300 KiB files go through upload sessions and ranged reads.
        let provider = try await setup.provider(chunkSize: 64 * 1024)
        let scratch = try path("/Scratch")
        try await provider.makeDirectory(scratch)
        let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: scratch)
        let expectedToRun = !testCase.requiredCapabilities.contains(.trash)
        #expect(outcome == .passed || !expectedToRun, "\(outcome)")
    }

    // MARK: Signing in

    @Test func connectSignsInWhenNoTokenIsSaved() async throws {
        let provider = try await setup.provider(signedIn: false, browser: ApprovingBrowser())
        #expect(try await provider.connect() == .root)
        let saved = try await setup.secrets.secret(for: SecretKey(profileID: setup.profile.id, kind: .oauthToken))
        #expect(saved == "refresh-new")
        #expect(setup.fake.calls == ["/oauth2/token", "/2/users/get_current_account"])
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
        #expect(setup.fake.calls.filter { $0 == "/oauth2/token" }.count == 2)
        #expect(setup.fake.exists("/After"))
    }

    // MARK: Rate limits

    @Test func rateLimitedCallWaitsForRetryAfter() async throws {
        let provider = try await setup.provider()
        setup.fake.failNext(
            "files/list_folder",
            StubResponse(status: 429, body: #"{"error_summary":"too_many_requests/"}"#, headers: ["Retry-After": "7"]),
            StubResponse(status: 503, body: "")
        )
        try await provider.makeDirectory(path("/A"))
        let items = try await provider.listAll(.root)
        #expect(items.map { $0.name } == ["A"])
        #expect(try setup.sleeps.withLock { $0 } == [.seconds(7), .seconds(2)])
    }

    @Test func retryAfterIsCapped() async throws {
        let provider = try await setup.provider()
        setup.fake.failNext("files/list_folder", StubResponse(status: 429, headers: ["Retry-After": "86400"]))
        _ = try await provider.listAll(.root)
        #expect(setup.sleeps.withLock { $0 } == [.seconds(60)])
    }

    @Test func givesUpAfterTheLastRetry() async throws {
        let provider = try await setup.provider(maxRetries: 2)
        let busy = StubResponse(status: 429, headers: ["Retry-After": "1"])
        setup.fake.failNext("files/list_folder", busy, busy, busy)
        await #expect {
            _ = try await provider.listAll(.root)
        } throws: { error in
            guard case let VFSError.underlying(_, underlying) = error else { return false }
            return underlying is RemoteError
        }
        #expect(try setup.sleeps.withLock { $0 }.count == 2)
    }

    @Test func otherServerErrorsAreNotRetried() async throws {
        let provider = try await setup.provider()
        setup.fake.failNext("files/create_folder_v2", StubResponse(status: 500))
        await #expect(throws: VFSError.self) { try await provider.makeDirectory(path("/A")) }
        #expect(setup.fake.calls.filter { $0 == "/2/files/create_folder_v2" }.count == 1)
    }

    // MARK: Listing and reading

    @Test func listingFollowsTheCursor() async throws {
        let provider = try await setup.provider(listLimit: 2)
        for name in ["a", "b", "c", "d", "e"] {
            setup.fake.put("/F/\(name)", Data(name.utf8))
        }
        var batches: [[String]] = []
        for try await batch in try provider.list(path("/F")) {
            batches.append(batch.map(\.name))
        }
        #expect(batches == [["a", "b"], ["c", "d"], ["e"]])
        #expect(setup.fake.calls.filter { $0 == "/2/files/list_folder/continue" }.count == 2)
    }

    @Test func readKeepsToTheRevisionItStartedWith() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.put("/f.txt", Data("old content!".utf8))
        var received = Data()
        var replaced = false
        for try await chunk in try provider.read(path("/f.txt"), range: nil) {
            received.append(chunk)
            if !replaced {
                // Another device saves a new version while this read is under way.
                setup.fake.put("/f.txt", Data("NEW CONTENT!".utf8))
                replaced = true
            }
        }
        #expect(received == Data("old content!".utf8))
    }

    @Test func readingAFolderOrTheRootThrows() async throws {
        let provider = try await setup.provider()
        try await provider.makeDirectory(path("/D"))
        for target in try [path("/D"), VFSPath.root] {
            await expectVFSError("isADirectory") { _ = try await readAll(provider, target) }
        }
    }

    @Test func pathsAreCaseInsensitive() async throws {
        let provider = try await setup.provider()
        try await upload(provider, path("/Report.txt"), Data("x".utf8))
        await expectVFSError("alreadyExists") {
            try await upload(provider, path("/report.TXT"), Data("y".utf8))
        }
        try await provider.move(path("/Report.txt"), to: path("/REPORT.txt"))
        #expect(setup.fake.storedName("/report.txt") == "REPORT.txt")
    }

    // MARK: Writing

    @Test func smallFileIsOneUploadWithItsHash() async throws {
        let provider = try await setup.provider(chunkSize: 1024)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let writer = try await provider.write(path("/ünïcødé 🎉.txt"), options: WriteOptions(modified: modified))
        try await writer.write(Data("hello".utf8))
        try await writer.commit()
        #expect(setup.fake.content("/ünïcødé 🎉.txt") == Data("hello".utf8))
        let header = try #require(setup.fake.contentArguments.last)
        #expect(header.unicodeScalars.allSatisfy { $0.isASCII })
        #expect(header.contains(#""content_hash":"\#(DropboxContentHasher.hash(Data("hello".utf8)))""#))
        #expect(header.contains(#""client_modified":"2023-11-14T22:13:20Z""#))
        #expect(header.contains(#""strict_conflict":true"#))
        #expect(try await provider.stat(path("/ünïcødé 🎉.txt")).modified == modified)
    }

    @Test func bigFileGoesThroughAnUploadSession() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        let writer = try await provider.write(path("/big.bin"), options: WriteOptions())
        for piece in ["abc", "defgh", "ijklmnop", "q"] {
            try await writer.write(Data(piece.utf8))
            #expect(!setup.fake.exists("/big.bin"), "invisible until committed")
        }
        try await writer.commit()
        #expect(setup.fake.content("/big.bin") == Data("abcdefghijklmnopq".utf8))
        let routes = setup.fake.calls.filter { $0.contains("upload") }
        #expect(routes == [
            "/2/files/upload_session/start", "/2/files/upload_session/append_v2",
            "/2/files/upload_session/append_v2", "/2/files/upload_session/append_v2",
            "/2/files/upload_session/finish",
        ])
        #expect(try await readAll(provider, path("/big.bin")) == Data("abcdefghijklmnopq".utf8))
    }

    @Test func failedChunkLeavesNothingAndClosesTheWriter() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.failNext("files/upload_session/append_v2", StubResponse(status: 500))
        let writer = try await provider.write(path("/f.bin"), options: WriteOptions())
        try await writer.write(Data("12345".utf8))
        await #expect(throws: VFSError.self) { try await writer.write(Data("6789".utf8)) }
        await expectVFSError("writerClosed") { try await writer.commit() }
        #expect(!setup.fake.exists("/f.bin"))
    }

    @Test func cancelledUploadLeavesNothing() async throws {
        let waiting = OSAllocatedUnfairLock(initialState: false)
        let provider = try await setup.provider(chunkSize: 4) { duration in
            waiting.withLock { $0 = true }
            try await Task.sleep(for: duration * 1000)
        }
        setup.fake.failNext("files/upload_session/append_v2", StubResponse(status: 429, headers: ["Retry-After": "5"]))
        let target = try path("/f.bin")
        let task = Task {
            let writer = try await provider.write(target, options: WriteOptions())
            try await writer.write(Data("123456789".utf8))
            try await writer.commit()
        }
        while !waiting.withLock({ $0 }) {
            await Task.yield()
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!setup.fake.exists("/f.bin"))
    }

    @Test func damagedUploadIsRemoved() async throws {
        let provider = try await setup.provider()
        setup.fake.tamperWithHashes()
        await #expect(throws: VFSError.self) { try await upload(provider, path("/f.txt"), Data("x".utf8)) }
        #expect(!setup.fake.exists("/f.txt"))
    }

    @Test func writeIntoMissingFolderThrows() async throws {
        let provider = try await setup.provider()
        await expectVFSError("notFound") {
            _ = try await provider.write(path("/Missing/f.txt"), options: WriteOptions())
        }
    }

    // MARK: Copying

    @Test func overwritingCopyGoesThroughADpart() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        try await provider.copy(path("/src.txt"), to: path("/dst.txt"), options: WriteOptions(overwrite: true)) { _ in }
        #expect(setup.fake.content("/dst.txt") == Data("new".utf8))
        #expect(!setup.fake.exists("/.dst.txt.dpart"))
    }

    @Test func failedRenameKeepsTheDpartWhenTheOldFileIsGone() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        setup.fake.failNext("files/move_v2", StubResponse(status: 500))
        await #expect(throws: VFSError.self) {
            try await provider
                .copy(path("/src.txt"), to: path("/dst.txt"), options: WriteOptions(overwrite: true)) { _ in }
        }
        // The new content is never lost: it waits under the temp name.
        #expect(setup.fake.content("/.dst.txt.dpart") == Data("new".utf8))
    }

    @Test func failedDeleteOfTheOldFileDropsTheCopy() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/src.txt", Data("new".utf8))
        setup.fake.put("/dst.txt", Data("old".utf8))
        // The first delete clears a leftover `.dpart`; the second is the old file's.
        setup.fake.failNext("files/delete_v2", StubResponse(status: 500), StubResponse(status: 500))
        await #expect(throws: VFSError.self) {
            try await provider
                .copy(path("/src.txt"), to: path("/dst.txt"), options: WriteOptions(overwrite: true)) { _ in }
        }
        #expect(setup.fake.content("/dst.txt") == Data("old".utf8))
        #expect(!setup.fake.exists("/.dst.txt.dpart"))
    }
}
