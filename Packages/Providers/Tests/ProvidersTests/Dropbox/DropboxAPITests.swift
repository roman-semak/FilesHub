import Core
import CryptoKit
import Foundation
import Testing
@testable import Providers

struct DropboxAPITests {
    @Test func headerArgumentsAreASCII() throws {
        let header = try DropboxAPI.headerJSON(DropboxPathArg(path: "/Café/🎉 \u{7F}.txt"))
        let escaped = ["/Caf", "u00e9/", "ud83c", "udf89 ", "u007f.txt"].joined(separator: "\\")
        #expect(header == #"{"path":""# + escaped + #""}"#)
        // Still the same JSON once decoded.
        let decoded = try JSONSerialization.jsonObject(with: Data(header.utf8)) as? [String: String]
        #expect(decoded?["path"] == "/Café/🎉 \u{7F}.txt")
    }

    @Test func rootIsTheEmptyPath() throws {
        #expect(DropboxAPI.path(.root).isEmpty)
        #expect(try DropboxAPI.path(VFSPath("/a/b")) == "/a/b")
    }

    @Test func uploadArgumentFlattensTheCommit() throws {
        let commit = DropboxCommitInfo(path: "/f", overwrite: true, modified: Date(timeIntervalSince1970: 0))
        let json = try String(
            bytes: DropboxAPI.encoder.encode(DropboxUploadArg(commit: commit, contentHash: "h")), encoding: .utf8
        )
        #expect(json == #"{"autorename":false,"client_modified":"1970-01-01T00:00:00Z","content_hash":"h","#
            + #""mode":{".tag":"overwrite"},"path":"/f","strict_conflict":true}"#)
    }

    @Test func contentHashOfNothingIsTheHashOfNoBlocks() {
        #expect(DropboxContentHasher.hash(Data()) == hex(SHA256.hash(data: Data())))
    }

    @Test func contentHashHashesFourMiBBlocks() {
        let size = DropboxContentHasher.blockSize
        let data = Data((0 ..< size + 10).map { UInt8($0 % 251) })
        var joined = Data(SHA256.hash(data: data.prefix(size)))
        joined.append(contentsOf: SHA256.hash(data: data.suffix(10)))
        #expect(DropboxContentHasher.hash(data) == hex(SHA256.hash(data: joined)))

        // Fed in uneven pieces, the result is the same.
        var hasher = DropboxContentHasher()
        var rest = data[...]
        while !rest.isEmpty {
            hasher.update(Data(rest.prefix(1_000_003)))
            rest = rest.dropFirst(1_000_003)
        }
        #expect(hasher.finalize() == DropboxContentHasher.hash(data))
    }

    @Test func tuningKeepsChunksInFourMiBSteps() {
        #expect(DropboxTuning(uploadChunkSize: 10 * 1024 * 1024).uploadChunkSize == 8 * 1024 * 1024)
        #expect(DropboxTuning(uploadChunkSize: 1).uploadChunkSize == DropboxTuning.chunkUnit)
        #expect(DropboxTuning(uploadChunkSize: .max).uploadChunkSize == 148 * 1024 * 1024)
        #expect(DropboxTuning(listLimit: 50000).listLimit == 2000)
    }

    private func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
