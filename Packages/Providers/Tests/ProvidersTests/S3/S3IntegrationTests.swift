import Connections
import ConnectionsTestSupport
import Core
import Foundation
import os
import SotoS3
import Testing
import VFS
import VFSContract
@testable import Providers

/// The local moto server started by `Tests/Integration/servers.sh`. Moto takes any access key.
struct S3TestServer {
    let endpoint: String

    static let current: S3TestServer? = {
        let env = ProcessInfo.processInfo.environment
        guard env["DUALPANE_INTEGRATION"] == "1", let endpoint = env["DUALPANE_IT_S3_ENDPOINT"] else { return nil }
        return S3TestServer(endpoint: endpoint)
    }()

    func profile(bucket: String?) -> ConnectionProfile {
        ConnectionProfile(
            name: "s3", kind: .s3, host: "", user: "testing", auth: .accessKey,
            endpoint: endpoint, bucket: bucket, pathStyle: true
        )
    }

    func provider(
        bucket: String?, tuning: S3Tuning = S3Tuning(pageSize: 100),
        prompter: ScriptedPrompter = ScriptedPrompter(), secrets: InMemorySecretStore? = nil
    ) async throws -> (S3Provider, ConnectionProfile) {
        let profile = profile(bucket: bucket)
        let store = secrets ?? InMemorySecretStore()
        if secrets == nil {
            try await store.setSecret("testing", for: SecretKey(profileID: profile.id, kind: .secretAccessKey))
        }
        let context = S3ConnectionContext(secrets: store, prompter: prompter, tuning: tuning)
        return (S3Provider(profile: profile, context: context), profile)
    }
}

@Suite(.enabled(if: S3TestServer.current != nil, "needs Tests/Integration/servers.sh and DUALPANE_INTEGRATION=1"))
struct S3IntegrationTests {
    private let server: S3TestServer
    /// One bucket per test, so tests run in parallel without seeing each other.
    private let bucket = "dp-\(UUID().uuidString.prefix(8).lowercased())"

    init() throws {
        server = try #require(S3TestServer.current)
    }

    /// A raw client for checks the provider doesn't expose (markers, unfinished uploads).
    private func withRaw(_ body: (S3) async throws -> Void) async throws {
        let session = S3Session(profile: server.profile(bucket: bucket), keyID: "testing", secret: "testing")
        do {
            try await body(session.s3)
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
    }

    /// Creates the bucket, runs `body` with a provider rooted in it, then empties and removes the bucket.
    private func withBucket(
        tuning: S3Tuning = S3Tuning(pageSize: 100),
        _ body: (S3Provider) async throws -> Void
    ) async throws {
        let (admin, _) = try await server.provider(bucket: nil)
        try await admin.makeDirectory(VFSPath.root.appending(bucket))
        let (provider, _) = try await server.provider(bucket: bucket, tuning: tuning)
        do {
            try await body(provider)
        } catch {
            await cleanUp(provider, admin)
            throw error
        }
        await cleanUp(provider, admin)
    }

    private func cleanUp(_ provider: S3Provider, _ admin: S3Provider) async {
        let bucket = bucket
        try? await withRaw { s3 in
            let keys = try await provider.allKeys(under: S3Location(bucket: bucket, key: ""), s3).map(\.key)
            try await provider.deleteKeys(keys, bucket: bucket, s3)
            _ = try await s3.deleteBucket(.init(bucket: bucket))
        }
        await provider.disconnect()
        await admin.disconnect()
    }

    private func unfinishedUploads() async throws -> Int {
        var count = 0
        try await withRaw { s3 in
            count = try await s3.listMultipartUploads(.init(bucket: bucket)).uploads?.count ?? 0
        }
        return count
    }

    private static func payload(_ count: Int) -> Data {
        var data = Data(capacity: count)
        var block = [UInt8](repeating: 0, count: 4096)
        var index = 0
        while data.count < count {
            for offset in block.indices {
                block[offset] = UInt8(truncatingIfNeeded: (index + offset) &* 31 &+ index >> 12)
            }
            data.append(contentsOf: block.prefix(count - data.count))
            index += block.count
        }
        return data
    }

    // MARK: Contract

    @Test(arguments: ProviderContract.Case.allCases)
    func contract(_ testCase: ProviderContract.Case) async throws {
        try await withBucket { provider in
            let scratch = try VFSPath("/scratch")
            try await provider.makeDirectory(scratch)
            let outcome = try await ProviderContract.run(testCase, provider: provider, scratch: scratch)
            if case let .skipped(missing) = outcome {
                #expect(missing == [.trash], "only the Trash may be missing")
            }
        }
    }

    // MARK: S3 quirks

    @Test func emptyFolderIsAMarkerObject() async throws {
        try await withBucket { provider in
            try await provider.makeDirectory(VFSPath("/empty"))
            try await withRaw { s3 in
                let keys = try await s3.listObjectsV2(.init(bucket: bucket)).contents?.compactMap(\.key)
                #expect(keys == ["empty/"])
            }
            #expect(try await provider.listAll(.root).map(\.name) == ["empty"])
            #expect(try await provider.listAll(VFSPath("/empty")).isEmpty)
            try await provider.delete(VFSPath("/empty"), recursive: false)
            #expect(try await provider.listAll(.root).isEmpty)
        }
    }

    @Test func foldersWithoutMarkersComeFromKeys() async throws {
        try await withBucket { provider in
            try await withRaw { s3 in
                _ = try await s3.putObject(.init(body: .init(string: "x"), bucket: bucket, key: "a/b/c.txt"))
            }
            #expect(try await provider.stat(VFSPath("/a")).kind == .directory)
            #expect(try await provider.listAll(VFSPath("/a")).map(\.name) == ["b"])
            #expect(try await provider.readAll(VFSPath("/a/b/c.txt")) == Data("x".utf8))
            // Writing next to it works although "/a/b" has no marker.
            try await provider.writeAll(VFSPath("/a/b/d.txt"), data: Data("y".utf8))
            #expect(try await provider.listAll(VFSPath("/a/b")).map(\.name).sorted() == ["c.txt", "d.txt"])
        }
    }

    @Test func fileAndFolderWithTheSameNameShowOnlyTheFolder() async throws {
        try await withBucket { provider in
            try await withRaw { s3 in
                _ = try await s3.putObject(.init(body: .init(string: "file"), bucket: bucket, key: "x"))
                _ = try await s3.putObject(.init(body: .init(string: "inner"), bucket: bucket, key: "x/y"))
            }
            let items = try await provider.listAll(.root)
            #expect(items.map(\.name) == ["x"])
            #expect(items.first?.kind == .directory)
            #expect(try await provider.stat(VFSPath("/x")).kind == .directory)
        }
    }

    @Test func longListingsArriveInPages() async throws {
        try await withBucket(tuning: S3Tuning(pageSize: 100)) { provider in
            let count = 1050
            try await withRaw { s3 in
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for worker in 0 ..< 16 {
                        group.addTask {
                            for index in stride(from: worker, to: count, by: 16) {
                                _ = try await s3.putObject(.init(
                                    body: .init(string: "\(index)"), bucket: bucket,
                                    key: String(format: "many/f%05d.txt", index)
                                ))
                            }
                        }
                    }
                    try await group.waitForAll()
                }
            }
            var batches = 0
            var names = Set<String>()
            let folder = try VFSPath("/many")
            for try await batch in provider.list(folder) {
                batches += 1
                names.formUnion(batch.map(\.name))
            }
            #expect(names.count == count)
            #expect(batches >= 11)
        }
    }

    @Test func namesWithSpacesAndUnicodeSurviveAMove() async throws {
        try await withBucket { provider in
            let folder = try VFSPath("/Фото 2024")
            try await provider.makeDirectory(folder)
            try await provider.writeAll(folder.appending("a b?.txt"), data: Data("1".utf8))
            try await provider.makeDirectory(folder.appending("inner"))
            try await provider.writeAll(folder.appending("inner").appending("ü.txt"), data: Data("2".utf8))

            let target = try VFSPath("/Moved & renamed")
            try await provider.move(folder, to: target)
            #expect(try await provider.readAll(target.appending("a b?.txt")) == Data("1".utf8))
            #expect(try await provider.readAll(target.appending("inner").appending("ü.txt")) == Data("2".utf8))
            #expect(try await provider.listAll(target.appending("inner")).map(\.name) == ["ü.txt"])
            await #expect(throws: VFSError.self) { _ = try await provider.stat(folder) }
            #expect(try await provider.listAll(.root).map(\.name) == ["Moved & renamed"])
        }
    }

    // MARK: Multipart

    @Test func bigFilesGoUpInPartsAndReadBack() async throws {
        try await withBucket(tuning: S3Tuning(partSize: S3Tuning.minimumPartSize)) { provider in
            let file = try VFSPath("/big.bin")
            let payload = Self.payload(12 * 1024 * 1024 + 123)
            let writer = try await provider.write(file, options: WriteOptions())
            for start in stride(from: 0, to: payload.count, by: 1_000_000) {
                try await writer.write(payload[start ..< min(start + 1_000_000, payload.count)])
            }
            #expect(try await unfinishedUploads() == 1)
            await #expect(throws: VFSError.self) { _ = try await provider.stat(file) }
            try await writer.commit()
            #expect(try await unfinishedUploads() == 0)
            #expect(try await provider.stat(file).size == Int64(payload.count))
            #expect(try await provider.readAll(file) == payload)
            let boundary = S3Tuning.minimumPartSize
            #expect(try await provider.readAll(file, range: Int64(boundary - 5) ..< Int64(boundary + 5))
                == payload[boundary - 5 ..< boundary + 5])
        }
    }

    @Test func abortLeavesNoPartsBehind() async throws {
        try await withBucket(tuning: S3Tuning(partSize: S3Tuning.minimumPartSize)) { provider in
            let file = try VFSPath("/aborted.bin")
            let writer = try await provider.write(file, options: WriteOptions())
            try await writer.write(Self.payload(11 * 1024 * 1024))
            #expect(try await unfinishedUploads() == 1)
            await writer.abort()
            #expect(try await unfinishedUploads() == 0)
            #expect(try await provider.listAll(.root).isEmpty)
        }
    }

    @Test func cancellingAnUploadAbortsIt() async throws {
        try await withBucket(tuning: S3Tuning(partSize: S3Tuning.minimumPartSize)) { provider in
            let writer = try await provider.write(VFSPath("/cancelled.bin"), options: WriteOptions())
            try await writer.write(Self.payload(6 * 1024 * 1024))
            #expect(try await unfinishedUploads() == 1)
            let chunk = Self.payload(6 * 1024 * 1024)
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await writer.write(chunk)
            }
            await #expect(throws: (any Error).self) { try await task.value }
            #expect(try await unfinishedUploads() == 0)
            await #expect(throws: VFSError.self) { try await writer.write(Data([1])) }
        }
    }

    @Test func bigObjectsAreCopiedOnTheServerInParts() async throws {
        let tuning = S3Tuning(singleCopyLimit: 6 * 1024 * 1024, copyPartSize: Int64(S3Tuning.minimumPartSize))
        try await withBucket(tuning: tuning) { provider in
            let payload = Self.payload(12 * 1024 * 1024)
            try await provider.writeAll(VFSPath("/source.bin"), data: payload)
            let reports = ProgressReports()
            try await provider.copy(
                VFSPath("/source.bin"), to: VFSPath("/copy.bin"), options: WriteOptions(),
                progress: { reports.add($0) }
            )
            #expect(try await provider.readAll(VFSPath("/copy.bin")) == payload)
            #expect(reports.values == [5_242_880, 10_485_760, 12_582_912])
            #expect(try await unfinishedUploads() == 0)
        }
    }

    // MARK: Buckets and login

    @Test func withoutABucketTheRootListsBuckets() async throws {
        try await withBucket { _ in
            let (admin, _) = try await server.provider(bucket: nil)
            defer { Task { await admin.disconnect() } }
            let root = try await admin.listAll(.root)
            #expect(root.contains { $0.name == bucket && $0.kind == .directory })
            try await admin.writeAll(VFSPath.root.appending(bucket).appending("f.txt"), data: Data("x".utf8))
            #expect(try await admin.listAll(VFSPath.root.appending(bucket)).map(\.name) == ["f.txt"])
            await #expect(throws: VFSError.self) {
                try await admin.makeDirectory(VFSPath.root.appending(bucket))
            }
        }
    }

    @Test func missingSecretIsAskedForAndRemembered() async throws {
        let secrets = InMemorySecretStore()
        let prompter = ScriptedPrompter(passwords: [SecretAnswer(secret: "testing", remember: true)])
        let (provider, profile) = try await server.provider(bucket: nil, prompter: prompter, secrets: secrets)
        _ = try await provider.connect()
        await provider.disconnect()
        #expect(await prompter.asked == [.password(failedBefore: false)])
        #expect(try await secrets.secret(for: SecretKey(profileID: profile.id, kind: .secretAccessKey)) == "testing")
    }

    @Test func cancelledPromptCancelsTheConnection() async throws {
        let (provider, _) = try await server.provider(bucket: nil, secrets: InMemorySecretStore())
        await #expect(throws: RemoteError.cancelledByUser) { _ = try await provider.connect() }
    }
}

/// Progress values from a `@Sendable` callback.
final class ProgressReports: Sendable {
    private let storage = OSAllocatedUnfairLock<[Int64]>(initialState: [])

    var values: [Int64] {
        storage.withLock { $0 }
    }

    func add(_ value: Int64) {
        storage.withLock { $0.append(value) }
    }
}
