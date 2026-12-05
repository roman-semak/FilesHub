import Core
import Foundation

/// Where a path lives in S3: a bucket and a key. `key` is empty for the bucket's root.
///
/// S3 has no folders, only keys with slashes. A path `/photos/2024` in bucket `b` is the "folder"
/// of every key starting with `photos/2024/`; it may also have an empty marker object
/// `photos/2024/` (what `makeDirectory` creates, and what the AWS console creates).
struct S3Location: Hashable, Sendable {
    let bucket: String
    let key: String

    var isBucketRoot: Bool {
        key.isEmpty
    }

    /// Prefix shared by everything inside this folder: `photos/2024/`, or empty at the bucket root.
    var childPrefix: String {
        key.isEmpty ? "" : key + "/"
    }

    /// `x-amz-copy-source` value. It is a raw header, so the key must be percent-encoded
    /// (a `?` would otherwise start a version id).
    var copySource: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))
        let encoded = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
        return "\(bucket)/\(encoded)"
    }

    /// The location of `fullKey`, which starts with `oldPrefix`, after moving to `newPrefix`.
    func replacingPrefix(_ oldPrefix: String, with newPrefix: String, in fullKey: String) -> String {
        newPrefix + fullKey.dropFirst(oldPrefix.count)
    }
}

/// Maps paths to S3 locations. With a fixed bucket, `/` is that bucket. Without one, `/` lists
/// every bucket and the first path component is the bucket name.
struct S3PathMapper: Sendable {
    let fixedBucket: String?

    /// The location of `path`, or `nil` for the list of buckets.
    func location(_ path: VFSPath) -> S3Location? {
        if let fixedBucket {
            return S3Location(bucket: fixedBucket, key: path.components.joined(separator: "/"))
        }
        guard let bucket = path.components.first else { return nil }
        return S3Location(bucket: bucket, key: path.components.dropFirst().joined(separator: "/"))
    }

    /// The path of a key (without a trailing slash), or `nil` if the key can't be a path
    /// (e.g. `a//b` or `a/./b`, which S3 allows). Such keys are left out of listings.
    func path(bucket: String, key: String) -> VFSPath? {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        let components = fixedBucket == nil ? [bucket] + parts : parts
        var path = VFSPath.root
        for component in components {
            guard let next = try? path.appending(component) else { return nil }
            path = next
        }
        return path
    }
}
