import Core
import Foundation

/// Maps request URLs to provider paths and back.
///
/// The server publishes the provider folder `root` at `/<volume name>/`: the system's WebDAV
/// client names the mounted volume after the URL's last path component. Every name is
/// percent-encoded on the way out and decoded on the way in, component by component, so names
/// with spaces, `&`, `%`, `#` or any Unicode survive the round trip byte for byte.
struct DAVPaths: Sendable {
    /// The provider folder shown as the volume's root.
    let root: VFSPath
    /// The volume name, the URL's first path component.
    let volumeName: String
    /// `/<encoded volume name>/`.
    let prefix: String

    init(root: VFSPath, volumeName: String) {
        self.root = root
        self.volumeName = volumeName
        prefix = "/" + Self.encode(volumeName) + "/"
    }

    /// The provider path for a request target or `Destination` header: an origin-form path
    /// (`/Vol/a%20b`) or an absolute URL. `nil` when it is outside the volume or not a valid path
    /// (bad escapes, `..`, an encoded `/` or NUL inside a name).
    func path(for target: String) -> VFSPath? {
        var encodedPath = target
        if !target.hasPrefix("/") {
            guard let components = URLComponents(string: target), components.scheme != nil else { return nil }
            encodedPath = components.percentEncodedPath
        }
        if let query = encodedPath.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            encodedPath = String(encodedPath[..<query])
        }
        // Compare decoded names: clients may escape more or fewer characters than we do.
        var names: [String] = []
        for part in encodedPath.split(separator: "/", omittingEmptySubsequences: true) {
            guard let name = part.removingPercentEncoding, !name.contains("\0") else { return nil }
            names.append(name)
        }
        guard let first = names.first, first.utf8.elementsEqual(volumeName.utf8) else { return nil }
        var path = root
        for name in names.dropFirst() {
            guard let next = try? path.appending(name) else { return nil }
            path = next
        }
        return path
    }

    /// The encoded href of `path`; collections end with `/`, as WebDAV clients expect.
    func href(for path: VFSPath, isCollection: Bool) -> String {
        let relative = path.components.dropFirst(root.components.count)
        let encoded = relative.map(Self.encode).joined(separator: "/")
        if encoded.isEmpty {
            return prefix
        }
        return prefix + encoded + (isCollection ? "/" : "")
    }

    /// Percent-encodes everything except RFC 3986 unreserved characters. Stricter than needed, so
    /// an href never contains a character that XML or a URL parser would treat specially.
    static func encode(_ name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
}
