import Connections
import Core
import Foundation
import Testing
import VFS
@testable import Providers

extension FTPServerSuite {
    /// Many mixed requests at once over the connection pool (4 connections): listings, uploads,
    /// renames, downloads, deletes. Catches replies left behind on a pooled connection that the
    /// next request would misread (ADR 0008: "Bad PASV/EPSV response: 200").
    struct FTPStressTests {
        @Test(arguments: [ConnectionKindArgument.plain, .explicitTLS])
        func mixedConcurrentRequests(_ kind: ConnectionKindArgument) async throws {
            let server = try #require(FTPTestServer.current)
            let temp = try TempDirectory()
            defer { temp.remove() }
            let profile = server.profile(kind.kind)
            let provider = try await FTPProvider(
                profile: profile,
                context: server.context(folder: temp.url, profile: profile)
            )
            let sandbox = try VFSPath("/stress-\(UUID().uuidString.prefix(8))")
            try await provider.makeDirectory(sandbox)

            try await withThrowingTaskGroup(of: Void.self) { group in
                for index in 0 ..< 40 {
                    group.addTask {
                        let name = try sandbox.appending("f\(index).txt")
                        let content = Data("file \(index)".utf8)
                        let writer = try await provider.write(name, options: WriteOptions())
                        try await writer.write(content)
                        try await writer.commit()
                        _ = try await provider.listAll(sandbox)
                        #expect(try await provider.stat(name).size == Int64(content.count))
                        let renamed = try sandbox.appending("g\(index).txt")
                        try await provider.move(name, to: renamed)
                        #expect(try await provider.readAll(renamed) == content)
                        try await provider.delete(renamed, recursive: false)
                    }
                }
                try await group.waitForAll()
            }
            #expect(try await provider.listAll(sandbox).isEmpty)
            try await provider.delete(sandbox, recursive: true)
        }

        /// A range read stops the download early; the server's final reply to it may still be on the
        /// control connection. A listing on the same connection must not misread it as its own.
        @Test(arguments: [ConnectionKindArgument.plain, .explicitTLS])
        func listingAfterAnEarlyStoppedDownloadStaysInSync(_ kind: ConnectionKindArgument) async throws {
            let server = try #require(FTPTestServer.current)
            let temp = try TempDirectory()
            defer { temp.remove() }
            let profile = server.profile(kind.kind)
            var context = try await server.context(folder: temp.url, profile: profile)
            context.maxConnections = 1
            let provider = FTPProvider(profile: profile, context: context)
            let sandbox = try VFSPath("/sync-\(UUID().uuidString.prefix(8))")
            try await provider.makeDirectory(sandbox)
            let file = try sandbox.appending("big.bin")
            let content = Data((0 ..< 3_000_000).map { UInt8(truncatingIfNeeded: $0) })
            let writer = try await provider.write(file, options: WriteOptions())
            try await writer.write(content)
            try await writer.commit()

            for _ in 0 ..< 25 {
                #expect(try await provider.readAll(file, range: 10 ..< 20) == content[10 ..< 20])
                #expect(try await provider.listAll(sandbox).map(\.name) == ["big.bin"])
            }
            try await provider.delete(sandbox, recursive: true)
        }
    }
}

/// `ConnectionKind` isn't `CustomTestStringConvertible`; this keeps test names readable.
enum ConnectionKindArgument: String, CaseIterable, Sendable {
    case plain, explicitTLS

    var kind: ConnectionKind {
        self == .plain ? .ftp : .ftps
    }
}
