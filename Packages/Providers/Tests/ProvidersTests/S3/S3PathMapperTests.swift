import Core
import Testing
@testable import Providers

struct S3PathMapperTests {
    @Test func fixedBucketMapsTheWholePathToTheKey() throws {
        let mapper = S3PathMapper(fixedBucket: "media")
        #expect(mapper.location(.root) == S3Location(bucket: "media", key: ""))
        #expect(try mapper.location(VFSPath("/photos/2024")) == S3Location(bucket: "media", key: "photos/2024"))
        #expect(try mapper.path(bucket: "media", key: "photos/2024/a.jpg") == VFSPath("/photos/2024/a.jpg"))
    }

    @Test func withoutABucketTheFirstComponentIsTheBucket() throws {
        let mapper = S3PathMapper(fixedBucket: nil)
        #expect(mapper.location(.root) == nil)
        #expect(try mapper.location(VFSPath("/media")) == S3Location(bucket: "media", key: ""))
        #expect(try mapper.location(VFSPath("/media/a/b")) == S3Location(bucket: "media", key: "a/b"))
        #expect(try mapper.path(bucket: "media", key: "a/b") == VFSPath("/media/a/b"))
    }

    @Test func keysThatCantBePathsAreSkipped() {
        let mapper = S3PathMapper(fixedBucket: "b")
        #expect(mapper.path(bucket: "b", key: "a//b") == nil)
        #expect(mapper.path(bucket: "b", key: "a/./b") == nil)
        #expect(mapper.path(bucket: "b", key: "../escape") == nil)
    }

    @Test func prefixesAndCopySource() {
        let folder = S3Location(bucket: "b", key: "a b/ü?x")
        #expect(folder.childPrefix == "a b/ü?x/")
        #expect(S3Location(bucket: "b", key: "").childPrefix == "")
        // Raw header: spaces, non-ASCII and `?` are encoded, slashes are not.
        #expect(folder.copySource == "b/a%20b/%C3%BC%3Fx")
        #expect(folder.replacingPrefix("old/", with: "new/", in: "old/x/y") == "new/x/y")
    }

    @Test func tuningKeepsS3Limits() {
        let tuning = S3Tuning(pageSize: 5000, partSize: 1, singleCopyLimit: 0, copyPartSize: 1)
        #expect(tuning.pageSize == 1000)
        #expect(tuning.partSize == S3Tuning.minimumPartSize)
        #expect(tuning.copyPartSize == Int64(S3Tuning.minimumPartSize))
        #expect(tuning.singleCopyLimit == 1)
    }
}
