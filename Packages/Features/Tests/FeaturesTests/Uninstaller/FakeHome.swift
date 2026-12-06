import Foundation
@testable import Features

/// A throwaway home folder in the temp directory with planted `Library` items. Tests never look
/// at the real `~/Library`, `/Library` or `/Applications`.
final class FakeHome {
    let root: URL
    let home: URL
    let systemLibrary: URL
    let applications: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "dualpane-uninstaller-\(UUID().uuidString)", directoryHint: .isDirectory)
        home = root.appending(path: "home", directoryHint: .isDirectory)
        systemLibrary = root.appending(path: "SystemLibrary", directoryHint: .isDirectory)
        applications = root.appending(path: "Applications", directoryHint: .isDirectory)
        for folder in [home, systemLibrary, applications] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    var scanner: LeftoverScanner {
        LeftoverScanner(home: home, systemLibrary: systemLibrary)
    }

    /// Plants `~/Library/<relative>`: a folder (with one file inside) or, with `file`, a file.
    @discardableResult
    func plant(_ relative: String, file: Bool = false, data: Data = Data("x".utf8)) throws -> URL {
        try plant(relative, under: home.appending(path: "Library"), file: file, data: data)
    }

    /// Plants `/Library/<relative>` of the fake system library.
    @discardableResult
    func plantSystem(_ relative: String, file: Bool = false) throws -> URL {
        try plant(relative, under: systemLibrary, file: file, data: Data("x".utf8))
    }

    private func plant(_ relative: String, under base: URL, file: Bool, data: Data) throws -> URL {
        let url = base.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if file {
            try data.write(to: url)
        } else {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 10000).write(to: url.appending(path: "data.bin"))
        }
        return url
    }

    /// Creates a minimal `.app` bundle with an `Info.plist`.
    func makeApp(
        _ fileName: String,
        plist: [String: Any] = ["CFBundleIdentifier": "com.example.Notes", "CFBundleName": "Notes"]
    ) throws -> URL {
        let app = applications.appending(path: fileName, directoryHint: .isDirectory)
        let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        return app
    }

    /// A `launchd` property list.
    static func launchdPlist(label: String, program: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["Label": label, "ProgramArguments": [program, "--background"]],
            format: .xml,
            options: 0
        )
    }
}
