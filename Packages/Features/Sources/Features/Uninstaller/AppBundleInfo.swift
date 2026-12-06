import Foundation
import os
import Security

/// What the uninstaller knows about an application bundle, read from its `Info.plist` and,
/// when it is signed, its code signature.
public struct AppBundleInfo: Sendable, Hashable {
    /// The `.app` bundle.
    public let url: URL
    /// `CFBundleIdentifier`, e.g. `com.example.Notes`.
    public let bundleIdentifier: String
    /// The name shown to the user: `CFBundleDisplayName`, `CFBundleName`, or the file name.
    public let name: String
    /// `CFBundleExecutable`.
    public let executable: String?
    /// `CFBundleShortVersionString`, or `CFBundleVersion`.
    public let version: String?
    /// The signing team (e.g. `ABCDE12345`), which prefixes the app's group containers.
    /// `nil` for unsigned or ad-hoc signed apps.
    public let teamIdentifier: String?

    /// Creates the info directly (tests, previews).
    public init(
        url: URL,
        bundleIdentifier: String,
        name: String,
        executable: String? = nil,
        version: String? = nil,
        teamIdentifier: String? = nil
    ) {
        self.url = url
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.executable = executable
        self.version = version
        self.teamIdentifier = teamIdentifier
    }

    /// Names a "probable" leftover folder may carry: the display name, the bundle name and the
    /// file name. Names shorter than three characters are left out: they match far too much.
    public var searchNames: [String] {
        var names: [String] = []
        for candidate in [name, bundleName, url.deletingPathExtension().lastPathComponent] {
            guard let candidate, candidate.count >= 3,
                  !names.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame })
            else { continue }
            names.append(candidate)
        }
        return names
    }

    /// `CFBundleName`, kept for ``searchNames`` when it differs from the display name.
    private(set) var bundleName: String?

    private static let logger = Logger(subsystem: "app.dualpane", category: "uninstaller")

    /// Reads the bundle at `url`. Runs off the main actor (it reads files and the signature).
    /// - Parameter readsSignature: `false` skips the code signature (no team id), e.g. in tests.
    /// - Throws: ``UninstallerError/notAnApplication(_:)`` or
    ///   ``UninstallerError/missingBundleIdentifier(_:)``.
    public static func load(
        from url: URL,
        readsSignature: Bool = true
    ) async throws(UninstallerError) -> AppBundleInfo {
        var isDirectory: ObjCBool = false
        guard url.pathExtension.lowercased() == "app",
              FileManager().fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw .notAnApplication(url) }
        let plistURL = url.appending(components: "Contents", "Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw .notAnApplication(url) }
        guard let identifier = plist["CFBundleIdentifier"] as? String,
              !identifier.trimmingCharacters(in: .whitespaces).isEmpty
        else { throw .missingBundleIdentifier(url) }
        let fileName = url.deletingPathExtension().lastPathComponent
        let bundleName = nonEmpty(plist["CFBundleName"])
        var info = AppBundleInfo(
            url: url,
            bundleIdentifier: identifier,
            name: nonEmpty(plist["CFBundleDisplayName"]) ?? bundleName ?? fileName,
            executable: nonEmpty(plist["CFBundleExecutable"]),
            version: nonEmpty(plist["CFBundleShortVersionString"]) ?? nonEmpty(plist["CFBundleVersion"]),
            teamIdentifier: readsSignature ? teamIdentifier(of: url) : nil
        )
        info.bundleName = bundleName
        return info
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }

    /// The team id from the code signature, read-only through the Security framework (no
    /// `codesign` process). Validity isn't checked: the id is only used to find group containers.
    private static func teamIdentifier(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard status == errSecSuccess, let dictionary = info as? [String: Any] else {
            logger.debug("No signing information for an app (status \(status))")
            return nil
        }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
