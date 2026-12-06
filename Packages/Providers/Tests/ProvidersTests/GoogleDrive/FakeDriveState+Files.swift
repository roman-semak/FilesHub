import ConnectionsTestSupport
import CryptoKit
import Foundation
@testable import Providers

/// Items and metadata calls of ``FakeDriveState``.
extension FakeDriveState {
    // MARK: Items

    mutating func insert(
        name: String, mimeType: String, parent: String, data: Data = Data(), target: String? = nil,
        modified: Date? = nil
    ) -> String {
        counter += 1
        let id = "id\(counter)"
        items[id] = Item(
            id: id, name: name, mimeType: mimeType, parents: [parent], data: data, created: counter,
            modified: modified ?? Date(timeIntervalSince1970: 1_700_000_000 + Double(counter)), target: target
        )
        if !mimeType.hasPrefix(GoogleDriveAPI.workspacePrefix) {
            setContent(id, data)
        }
        return id
    }

    /// Stores `data` as the new head revision of the file `id`; older revisions are kept.
    mutating func setContent(_ id: String, _ data: Data) {
        guard var item = items[id] else { return }
        counter += 1
        let revision = "rev\(counter)"
        item.data = data
        item.revision = revision
        item.revisions[revision] = data
        items[id] = item
    }

    /// New content for the item at `path` (by names), as a new head revision.
    mutating func replace(_ path: String, _ data: Data) {
        guard let id = lookup(path) else { return }
        setContent(id, data)
    }

    /// Drops every revision of the item at `path` but the head, as Drive does with old ones.
    mutating func pruneRevisions(_ path: String) {
        guard let id = lookup(path), var item = items[id], let head = item.revision else { return }
        item.revisions = item.revisions.filter { $0.key == head }
        items[id] = item
    }

    /// Children not in the trash, in `name,createdTime` order.
    func children(of id: String) -> [Item] {
        items.values.filter { $0.parents.contains(id) && !$0.trashed }
            .sorted { ($0.name, $0.created, $0.id) < ($1.name, $1.created, $1.id) }
    }

    /// The id at `path` (`""` or `/` is the root), following names; the oldest wins on duplicates.
    func lookup(_ path: String) -> String? {
        var id = "root"
        for name in path.split(separator: "/") {
            guard let child = children(of: id).first(where: { $0.name == name }) else { return nil }
            id = child.id
        }
        return id
    }

    /// The id of the folder at `path`, made (with its parents) if missing.
    mutating func folderID(_ path: String) -> String {
        var id = "root"
        for name in path.split(separator: "/").map(String.init) {
            id = children(of: id).first { $0.name == name && $0.isFolder }?.id
                ?? insert(name: name, mimeType: GoogleDriveAPI.folderType, parent: id)
        }
        return id
    }

    func exists(_ id: String) -> Bool {
        id == "root" || items[id].map { !$0.trashed } == true
    }

    static func md5(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func describe(_ item: Item) -> [String: Any] {
        var object: [String: Any] = [
            "id": item.id, "name": item.name, "mimeType": item.mimeType,
            "createdTime": GoogleDriveAPI.timestamp(Date(timeIntervalSince1970: 1_600_000_000 + Double(item.created))),
            "modifiedTime": GoogleDriveAPI.timestamp(item.modified),
        ]
        if !item.mimeType.hasPrefix(GoogleDriveAPI.workspacePrefix) {
            object["size"] = String(item.data.count)
            object["md5Checksum"] = tamperChecksums ? "0badc0de" : Self.md5(item.data)
            object["headRevisionId"] = item.revision
        }
        if let target = item.target {
            object["shortcutDetails"] = ["targetId": target, "targetMimeType": items[target]?.mimeType ?? ""]
        }
        return object
    }

    // MARK: Listing

    /// `q` of the provider's searches: `'<id>' in parents and trashed = false [and name = '<name>']`.
    static func parseQuery(_ query: String) -> (parent: String, name: String?)? {
        guard let parent = literal(in: query, after: "") else { return nil }
        return (parent, literal(in: query, after: "name = "))
    }

    /// The `'…'` literal right after `prefix`, unescaped.
    static func literal(in text: String, after prefix: String) -> String? {
        guard let start = text.range(of: prefix + "'") else { return nil }
        var value = ""
        var escaped = false
        for character in text[start.upperBound...] {
            if escaped {
                value.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "'" {
                return value
            } else {
                value.append(character)
            }
        }
        return nil
    }

    mutating func list(_ query: [String: String]) -> StubResponse {
        listQueries.append(query)
        guard let (parent, name) = Self.parseQuery(query["q"] ?? ""), query["orderBy"] == "name,createdTime" else {
            return Self.error(400, "invalidQuery", "Invalid query")
        }
        guard exists(parent) else { return Self.notFound(parent) }
        let all = children(of: parent).filter { name == nil || $0.name == name }
        let size = Int(query["pageSize"] ?? "") ?? 100
        let offset = Int(query["pageToken"] ?? "") ?? 0
        let page = all.dropFirst(offset).prefix(size)
        var answer: [String: Any] = ["files": page.map(describe)]
        if offset + page.count < all.count {
            answer["nextPageToken"] = String(offset + page.count)
        }
        return Self.json(answer)
    }

    // MARK: Changes

    mutating func create(_ args: [String: Any]) -> StubResponse {
        let parent = (args["parents"] as? [String])?.first ?? "root"
        guard exists(parent) else { return Self.notFound(parent) }
        let id = insert(
            name: args["name"] as? String ?? "Untitled", mimeType: args["mimeType"] as? String ?? "", parent: parent
        )
        return items[id].map { Self.json(describe($0)) } ?? Self.notFound(id)
    }

    mutating func update(_ id: String, _ query: [String: String], _ args: [String: Any]) -> StubResponse {
        guard var item = items[id], !item.trashed else { return Self.notFound(id) }
        if let add = query["addParents"] {
            guard exists(add) else { return Self.notFound(add) }
            item.parents.append(add)
        }
        if let remove = query["removeParents"] {
            item.parents.removeAll { $0 == remove }
        }
        item.name = args["name"] as? String ?? item.name
        item.trashed = args["trashed"] as? Bool ?? item.trashed
        items[id] = item
        return Self.json(describe(item))
    }

    mutating func delete(_ id: String) -> StubResponse {
        guard items[id] != nil else { return Self.notFound(id) }
        var doomed = [id]
        while let next = doomed.popLast() {
            doomed += items.values.filter { $0.parents.contains(next) }.map(\.id)
            items[next] = nil
        }
        return StubResponse(status: 204)
    }

    mutating func copy(_ id: String, _ args: [String: Any]) -> StubResponse {
        guard let source = items[id], !source.trashed else { return Self.notFound(id) }
        guard !source.isFolder else { return Self.error(403, "cannotCopyFolder", "Folders can't be copied") }
        let parent = (args["parents"] as? [String])?.first ?? source.parents.first ?? "root"
        guard exists(parent) else { return Self.notFound(parent) }
        let copy = insert(
            name: args["name"] as? String ?? "Copy of \(source.name)", mimeType: source.mimeType, parent: parent,
            data: source.data
        )
        return items[copy].map { Self.json(describe($0)) } ?? Self.notFound(copy)
    }
}
