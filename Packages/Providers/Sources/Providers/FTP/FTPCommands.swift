import CCurl
import Core
import Foundation

/// The FTP requests the provider needs, each one curl call on a pooled connection.
extension FTPConnection {
    /// The raw listing of a folder from `MLSD` or `LIST`.
    func listing(_ server: FTPServer, path: VFSPath, command: String) async throws -> String {
        let body = BodyCollector()
        _ = try await perform(server, url: server.url(for: path, directory: true), configure: { easy in
            easy.set(CURLOPT_CUSTOMREQUEST, command)
        }, callbacks: { flag in
            .init(write: { body.append($0) }, isCancelled: { flag.isSet })
        })
        return body.text
    }

    /// Sends raw commands (e.g. `RNFR`/`RNTO`) after login and returns the reply lines.
    /// A command starting with `*` may fail without failing the request (curl's convention).
    func commands(_ server: FTPServer, _ commands: [String]) async throws -> FTPReply {
        for command in commands where command.contains("\r") || command.contains("\n") {
            throw RemoteError.protocolError(
                String(localized: "A name contains a line break, which FTP can’t send", bundle: .module)
            )
        }
        let list = SList(commands)
        return try await perform(server, url: server.url(for: .root), configure: { easy in
            easy.set(CURLOPT_NOBODY, 1)
            easy.set(CURLOPT_QUOTE, list: list.pointer)
        }, callbacks: { flag in
            // Keep the list alive until the request ran.
            withExtendedLifetime(list) { .init(isCancelled: { flag.isSet }) }
        })
    }

    /// Downloads `path` (optionally a byte range) into `channel`, which the reader drains.
    func retrieve(
        _ server: FTPServer,
        path: VFSPath,
        range: Range<Int64>?,
        into channel: TransferChannel
    ) async throws {
        _ = try await perform(server, url: server.url(for: path), configure: { easy in
            if let range {
                easy.set(CURLOPT_RANGE, "\(range.lowerBound)-\(range.upperBound - 1)")
                // A range that ends before the file does makes curl send ABOR. Servers answer it with
                // two or three replies depending on timing, so one may stay unread: don't reuse this
                // connection, or the next request would take that reply for its own (ADR 0008).
                easy.set(CURLOPT_FORBID_REUSE, 1)
            }
        }, callbacks: { flag in
            .init(write: { channel.putBlocking($0) }, isCancelled: { flag.isSet || channel.isCancelled })
        }, onCancel: { channel.cancel() })
    }

    /// Uploads what the writer puts into `channel` to `path` (`STOR`), until the channel finishes.
    func store(_ server: FTPServer, path: VFSPath, from channel: TransferChannel) async throws {
        let source = UploadSource(channel: channel)
        _ = try await perform(server, url: server.url(for: path), configure: { easy in
            easy.set(CURLOPT_UPLOAD, 1)
        }, callbacks: { flag in
            .init(read: { source.fill($0) }, isCancelled: { flag.isSet || channel.isCancelled })
        }, onCancel: { channel.cancel() })
    }
}

/// Collects a response body on curl's thread. `@unchecked Sendable`: only that thread writes,
/// and the async caller reads after the request completed.
private final class BodyCollector: @unchecked Sendable {
    private var data = Data()

    func append(_ chunk: Data) -> Bool {
        data.append(chunk)
        return true
    }

    /// Listings are UTF-8 on modern servers; old ones send Latin-1, which always decodes.
    var text: String {
        String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
    }
}

/// Feeds curl's read callback from a ``TransferChannel``. Used only on curl's thread.
private final class UploadSource: @unchecked Sendable {
    private let channel: TransferChannel
    private var pending = Data()
    private var offset = 0

    init(channel: TransferChannel) {
        self.channel = channel
    }

    /// Copies the next bytes into curl's buffer: count, 0 at the end, `nil` to abort.
    func fill(_ buffer: UnsafeMutableRawBufferPointer) -> Int? {
        while offset >= pending.count {
            guard let next = channel.takeBlocking() else {
                return channel.isCancelled ? nil : 0
            }
            pending = next
            offset = 0
        }
        let count = min(buffer.count, pending.count - offset)
        pending.withUnsafeBytes { source in
            buffer.copyMemory(from: UnsafeRawBufferPointer(rebasing: source[offset ..< offset + count]))
        }
        offset += count
        return count
    }
}

/// A `curl_slist` that frees itself. `@unchecked Sendable`: read-only after creation.
final class SList: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<curl_slist>?

    init(_ items: [String]) {
        var list: UnsafeMutablePointer<curl_slist>?
        for item in items {
            list = curl_slist_append(list, item)
        }
        pointer = list
    }

    deinit {
        curl_slist_free_all(pointer)
    }
}
