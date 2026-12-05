import CryptoKit
import Foundation

/// Dropbox's `content_hash`: SHA-256 of each 4 MiB block, then SHA-256 of those hashes joined,
/// as lowercase hex. Dropbox reports it for every file and checks it on every upload call.
struct DropboxContentHasher {
    static let blockSize = 4 * 1024 * 1024

    private var blockHashes = Data()
    private var block = SHA256()
    private var blockFill = 0

    /// Adds the next bytes of the content.
    mutating func update(_ data: Data) {
        var rest = data[...]
        while !rest.isEmpty {
            let take = min(Self.blockSize - blockFill, rest.count)
            block.update(data: rest.prefix(take))
            blockFill += take
            rest = rest.dropFirst(take)
            if blockFill == Self.blockSize {
                closeBlock()
            }
        }
    }

    /// The hash of everything added so far.
    func finalize() -> String {
        var copy = self
        if copy.blockFill > 0 {
            copy.closeBlock()
        }
        return SHA256.hash(data: copy.blockHashes).map { String(format: "%02x", $0) }.joined()
    }

    private mutating func closeBlock() {
        blockHashes.append(contentsOf: block.finalize())
        block = SHA256()
        blockFill = 0
    }

    /// The hash of `data`.
    static func hash(_ data: Data) -> String {
        var hasher = DropboxContentHasher()
        hasher.update(data)
        return hasher.finalize()
    }
}
