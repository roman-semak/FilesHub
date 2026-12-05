import Foundation

/// Generates throwaway keys with the system `ssh-keygen` into a temp folder.
enum KeyGen {
    static func make(
        _ type: String,
        bits: Int? = nil,
        passphrase: String = "",
        format: String? = nil,
        in folder: URL
    ) throws -> String {
        let path = folder.appending(path: "key-\(type)-\(UUID().uuidString.prefix(6))").path
        var arguments = ["-q", "-t", type, "-N", passphrase, "-C", "test", "-f", path]
        if let bits {
            arguments += ["-b", String(bits)]
        }
        if let format {
            arguments += ["-m", format]
        }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ssh-keygen")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return path
    }
}
