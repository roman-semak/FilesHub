import Features
import Foundation
import Testing

struct UpdateCheckerTests {
    private func release(tag: String, prerelease: Bool = false, draft: Bool = false) -> String {
        """
        {"tag_name":"\(tag)","name":"R","body":"Notes","html_url":"https://github.com/o/r/releases/tag/\(tag)",
         "prerelease":\(prerelease),"draft":\(draft)}
        """
    }

    private func checker(
        _ reply: StubGitHub.Reply, current: String = "1.0.0", repository: String = "o/r"
    ) -> (UpdateChecker, StubGitHub) {
        let stub = StubGitHub(reply)
        let checker = UpdateChecker(
            repository: repository, currentVersion: current, session: stub.session, apiBase: stub.apiBase
        )
        return (checker, stub)
    }

    @Test func reportsANewerRelease() async throws {
        let (checker, _) = checker(.response(status: 200, body: release(tag: "v1.10.0")), current: "1.2.0")
        let result = try await checker.check()
        guard case let .available(current, release) = result else {
            Issue.record("expected .available, got \(result)")
            return
        }
        #expect(current == "1.2.0")
        #expect(release.tagName == "v1.10.0")
        #expect(release.htmlURL.lastPathComponent == "v1.10.0")
    }

    @Test func reportsUpToDateForSameOrOlderTag() async throws {
        let (same, _) = checker(.response(status: 200, body: release(tag: "v1.0.0")))
        #expect(try await same.check() == .upToDate(current: "1.0.0"))
        let (older, _) = checker(.response(status: 200, body: release(tag: "0.9.0")))
        #expect(try await older.check() == .upToDate(current: "1.0.0"))
    }

    @Test func finalReleaseUpdatesAPreReleaseBuild() async throws {
        let (checker, _) = checker(.response(status: 200, body: release(tag: "v1.0.0")), current: "1.0.0-rc.1")
        guard case .available = try await checker.check() else {
            Issue.record("a final release should supersede its release candidate")
            return
        }
    }

    @Test func strayPreReleaseIsNotOfferedToStableUsers() async throws {
        let (checker, _) = checker(.response(status: 200, body: release(tag: "v2.0.0-beta.1", prerelease: true)))
        #expect(try await checker.check() == .upToDate(current: "1.0.0"))
    }

    @Test func sendsGenericUserAgentAndGitHubAccept() async throws {
        let (checker, stub) = checker(
            .response(status: 200, body: release(tag: "v1.0.0")),
            repository: "owner/Repo.name"
        )
        _ = try await checker.check()
        let request = try #require(stub.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path() == "/repos/owner/Repo.name/releases/latest")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "DualPane-Updater")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.timeoutInterval <= 15)
    }

    @Test func mapsHTTPStatusesToErrors() async {
        let cases: [(Int, UpdateError)] = [
            (404, .noReleases), (403, .rateLimited), (429, .rateLimited), (500, .httpStatus(500)),
        ]
        for (status, expected) in cases {
            let (checker, _) = checker(.response(status: status, body: "{}"))
            await #expect(throws: expected) { try await checker.check() }
        }
    }

    @Test func transportFailureBecomesNetworkError() async {
        let (checker, _) = checker(.failure(.notConnectedToInternet))
        await #expect {
            try await checker.check()
        } throws: { error in
            guard case .network = error as? UpdateError else { return false }
            return true
        }
    }

    @Test func garbageBodyAndUnparsableTagAreInvalidResponse() async {
        let (garbage, _) = checker(.response(status: 200, body: "<html>"))
        await #expect(throws: UpdateError.invalidResponse) { try await garbage.check() }
        let (badTag, _) = checker(.response(status: 200, body: release(tag: "nightly")))
        await #expect(throws: UpdateError.invalidResponse) { try await badTag.check() }
        let (draft, _) = checker(.response(status: 200, body: release(tag: "v9.0.0", draft: true)))
        await #expect(throws: UpdateError.invalidResponse) { try await draft.check() }
    }

    @Test func rejectsBadRepositoryWithoutTouchingTheNetwork() async {
        for repository in ["", "owner", "a/b/c", "o/ r", "../x", "o/..", "./r", "o/r?x=1"] {
            let (checker, stub) = checker(.response(status: 200, body: "{}"), repository: repository)
            await #expect(throws: UpdateError.invalidRepository(repository)) { try await checker.check() }
            #expect(stub.requests.isEmpty)
        }
    }

    @Test func rejectsUnparsableCurrentVersion() async {
        let (checker, _) = checker(.response(status: 200, body: "{}"), current: "dev")
        await #expect(throws: UpdateError.invalidCurrentVersion("dev")) { try await checker.check() }
    }

    @Test func errorsHaveUserFacingDescriptions() {
        #expect(UpdateError.noReleases.errorDescription?.isEmpty == false)
        #expect(UpdateError.network(reason: "offline").failureReason == "offline")
    }
}
