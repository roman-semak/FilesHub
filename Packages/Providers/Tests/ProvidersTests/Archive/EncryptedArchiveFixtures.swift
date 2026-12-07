import Foundation

/// Password-protected fixture archives, made in temp folders at test time.
enum EncryptedArchiveFixtures {
    /// How the zip is encrypted.
    enum Method: String, CaseIterable, Sendable {
        /// Traditional PKWARE encryption, by Info-ZIP's `zip -P`.
        case zipCrypto
        /// WinZip AES-256, by `bsdtar --options zip:encryption=aes256`.
        case aes256

        /// Whether the tool that makes it is installed (tests are skipped otherwise).
        var isAvailable: Bool {
            FileManager.default.isExecutableFile(atPath: self == .zipCrypto ? "/usr/bin/zip" : "/usr/bin/bsdtar")
        }
    }

    /// Files in every encrypted fixture.
    static let files: [String: String] = [
        "secret.txt": "top secret",
        "docs/plan.md": "# Plan",
    ]

    /// Whether every tool the fixtures need is installed.
    static var toolsAvailable: Bool {
        Method.allCases.allSatisfy(\.isAvailable)
    }

    /// Writes `locked.zip` in `directory`, encrypted with `password`, and returns its URL.
    static func makeZip(_ method: Method, password: String, in directory: URL) throws -> URL {
        let source = directory.appendingPathComponent("src-\(UUID().uuidString)")
        try ArchiveFixtures.makeTree(files, in: source)
        let url = directory.appendingPathComponent("locked.zip")
        switch method {
        case .zipCrypto:
            try ArchiveFixtures.zip(output: url, source: source, password: password)
        case .aes256:
            try ArchiveFixtures.run(
                "/usr/bin/bsdtar",
                [
                    "--format",
                    "zip",
                    "--options",
                    "zip:encryption=aes256",
                    "--passphrase",
                    password,
                    "-cf",
                    url.path,
                    "secret.txt",
                    "docs",
                ],
                in: source
            )
        }
        return url
    }

    /// Writes `locked.zip` (ZipCrypto, by `zip -P`) whose password is exactly `passwordBytes`.
    ///
    /// `Process` arguments can't carry them: Foundation turns a String argument into its
    /// file-system form, which is decomposed (NFD), whatever the String held. So the bytes are
    /// written as octal `printf` escapes inside an ASCII-only shell command, and the shell
    /// hands them to `zip` untouched.
    static func makeZip(passwordBytes: [UInt8], in directory: URL) throws -> URL {
        let source = directory.appendingPathComponent("src-\(UUID().uuidString)")
        try ArchiveFixtures.makeTree(files, in: source)
        let url = directory.appendingPathComponent("locked.zip")
        let escaped = passwordBytes.map { String(format: "\\%03o", Int($0)) }.joined()
        // `$1` is the output path, passed as an argument so it needs no quoting here.
        try ArchiveFixtures.run(
            "/bin/sh",
            ["-c", "exec /usr/bin/zip -qr -P \"$(printf '\(escaped)')\" \"$1\" .", "sh", url.path],
            in: source
        )
        return url
    }

    /// A 7z whose header (the list of names) is AES-encrypted, as `7z a -p -mhe=on` makes it.
    /// No 7z tool ships with macOS, so it is written byte by byte; libarchive stops at the
    /// encrypted header's coder, so the "encrypted" bytes don't need to be real ciphertext.
    static func sevenZipWithEncryptedHeader() -> Data {
        let packed = Data(repeating: 0xAA, count: 16)
        let header = Data([
            0x17, // kEncodedHeader
            0x06, 0x00, 0x01, 0x09, 0x10, 0x00, // kPackInfo: at 0, 1 stream, kSize 16, kEnd
            0x07, 0x0B, 0x01, 0x00, // kUnPackInfo, kFolder, 1 folder, not external
            0x01, 0x04, 0x06, 0xF1, 0x07, 0x01, // 1 coder: 7zAES (06 F1 07 01)
            0x0C, 0x10, 0x00, // kCodersUnPackSize 16, kEnd
            0x00, // kEnd
        ])
        var tail = Data()
        tail.append(le64(UInt64(packed.count)))
        tail.append(le64(UInt64(header.count)))
        tail.append(ArchiveFixtures.le32(ArchiveFixtures.crc32(header)))
        var file = Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, 0x00, 0x04])
        file.append(ArchiveFixtures.le32(ArchiveFixtures.crc32(tail)))
        return file + tail + packed + header
    }

    private static func le64(_ value: UInt64) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}
