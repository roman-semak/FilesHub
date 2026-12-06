import Foundation

/// Builds fixture archives in temp folders: with the system's `zip` and `bsdtar`, or byte by byte
/// for entries no tool would write (path traversal, legacy code pages, missing folder entries).
enum ArchiveFixtures {
    /// Writes `files` (relative path → content; a trailing "/" makes a folder) under `root`.
    static func makeTree(_ files: [String: String], in root: URL) throws {
        for (path, content) in files {
            let url = root.appendingPathComponent(path)
            if path.hasSuffix("/") {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try Data(content.utf8).write(to: url)
            }
        }
    }

    /// Runs a tool in `directory` and fails the test on a non-zero exit.
    static func run(_ tool: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FixtureError(message: "\(tool) \(arguments) exited with \(process.terminationStatus)")
        }
    }

    /// `bsdtar` with the given creation flags (`-czf` for tar.gz, `--format 7zip -cf` for 7z…),
    /// archiving everything in `source` (as `./…` entries, like most tars).
    static func tar(_ flags: [String], output: URL, source: URL) throws {
        try run("/usr/bin/bsdtar", flags + [output.path, "."], in: source)
    }

    /// Info-ZIP `zip -r`, archiving everything in `source`.
    static func zip(output: URL, source: URL, password: String? = nil) throws {
        let secret = password.map { ["-P", $0] } ?? []
        try run("/usr/bin/zip", ["-qr"] + secret + [output.path, "."], in: source)
    }

    /// A stored (uncompressed) zip with exactly these raw names, no folder entries, and no UTF-8 flag.
    static func rawZip(_ entries: [(name: [UInt8], data: Data)]) -> Data {
        var local = Data()
        var central = Data()
        for entry in entries {
            let crc = crc32(entry.data)
            let offset = UInt32(local.count)
            local.append(le32(0x0403_4B50))
            local.append(le16(20) + le16(0) + le16(0) + le16(0) + le16(0))
            local.append(le32(crc) + le32(UInt32(entry.data.count)) + le32(UInt32(entry.data.count)))
            local.append(le16(UInt16(entry.name.count)) + le16(0))
            local.append(contentsOf: entry.name)
            local.append(entry.data)
            central.append(le32(0x0201_4B50))
            central.append(le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0))
            central.append(le32(crc) + le32(UInt32(entry.data.count)) + le32(UInt32(entry.data.count)))
            central.append(le16(UInt16(entry.name.count)) + le16(0) + le16(0) + le16(0) + le16(0))
            central.append(le32(0) + le32(offset))
            central.append(contentsOf: entry.name)
        }
        var end = le32(0x0605_4B50) + le16(0) + le16(0)
        end.append(le16(UInt16(entries.count)) + le16(UInt16(entries.count)))
        end.append(le32(UInt32(central.count)) + le32(UInt32(local.count)) + le16(0))
        return local + central + end
    }

    private static func le16(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func le32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }
}

struct FixtureError: Error, CustomStringConvertible {
    let message: String

    var description: String {
        message
    }
}
