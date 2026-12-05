import Foundation
import Testing
@testable import Connections

struct ProfileIssueTests {
    @Test func everyKindStartsWithALoginItSupports() {
        for kind in ConnectionKind.allCases {
            #expect(kind.supportedAuth.contains(kind.defaultAuth.kind), "\(kind)")
        }
    }

    @Test func hostIsRequiredOnlyWhereThereIsOne() {
        #expect(ConnectionProfile(name: "a", kind: .sftp, host: " ").issues == [.missingHost])
        #expect(ConnectionProfile(name: "a", kind: .webdavs, host: "").issues == [.missingHost])
        #expect(ConnectionProfile(name: "a", kind: .googleDrive, host: "", auth: .oauth).issues.isEmpty)
        #expect(ConnectionProfile(name: "a", kind: .dropbox, host: "", auth: .oauth).issues.isEmpty)
    }

    @Test func loginMustFitTheProtocol() {
        #expect(ConnectionProfile(name: "a", kind: .ftp, host: "h", auth: .sshConfig).issues == [.unsupportedAuth])
        #expect(ConnectionProfile(name: "a", kind: .dropbox, host: "", auth: .password).issues == [.unsupportedAuth])
        #expect(ConnectionProfile(name: "a", kind: .sftp, host: "h", auth: .privateKey(path: "")).issues
            == [.missingKeyFile])
        #expect(ConnectionProfile(name: "a", kind: .sftp, host: "h", auth: .privateKey(path: "~/k")).issues.isEmpty)
    }

    @Test func portRange() {
        #expect(ConnectionProfile(name: "a", kind: .smb, host: "h", port: 0, share: "s").issues == [.invalidPort])
        #expect(ConnectionProfile(name: "a", kind: .smb, host: "h", port: 70000, share: "s").issues == [.invalidPort])
    }

    @Test func s3NeedsAKeyIDAndChecksEndpointAndBucket() {
        let aws = ConnectionProfile(name: "a", kind: .s3, host: "", user: "AKIAEXAMPLE", auth: .accessKey)
        #expect(aws.issues.isEmpty)
        #expect(ConnectionProfile(name: "a", kind: .s3, host: "", auth: .accessKey).issues == [.missingAccessKeyID])

        var minio = aws
        minio.endpoint = "http://127.0.0.1:9000"
        minio.bucket = "my-bucket.v2"
        minio.pathStyle = true
        #expect(minio.issues.isEmpty)

        for bad in ["127.0.0.1:9000", "ftp://h", "https://", "https://key:secret@h"] {
            minio.endpoint = bad
            #expect(minio.issues == [.invalidEndpoint], "\(bad)")
        }
        minio.endpoint = nil
        for bad in ["ab", "Upper", "-start", "end-", "under_score", String(repeating: "a", count: 64)] {
            minio.bucket = bad
            #expect(minio.issues == [.invalidBucket], "\(bad)")
        }
    }

    @Test func smbNeedsAShare() {
        #expect(ConnectionProfile(name: "a", kind: .smb, host: "nas").issues == [.missingShare])
        #expect(ConnectionProfile(name: "a", kind: .smb, host: "nas", share: "Public").issues.isEmpty)
    }

    @Test func everyIssueHasAMessage() {
        let all: [ProfileIssue] = [
            .missingHost, .invalidPort, .unsupportedAuth, .missingKeyFile,
            .missingAccessKeyID, .invalidEndpoint, .invalidBucket, .missingShare,
        ]
        for issue in all {
            #expect(!(issue.errorDescription ?? "").isEmpty)
        }
    }
}
