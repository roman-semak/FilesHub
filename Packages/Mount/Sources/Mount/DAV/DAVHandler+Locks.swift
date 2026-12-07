import Core
import Foundation
import VFS

extension DAVHandler {
    /// `LOCK`: grants (or, without a body, refreshes) an exclusive write lock. Locking a name that
    /// doesn't exist creates an empty file there, as RFC 4918 §9.10.4 requires.
    func lock(_ head: HTTPRequestHead, path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        let request = try await body.collect(limit: HTTPLimits.maxXMLBody)
        let timeout = LockTable.timeout(from: head.headers["Timeout"])
        let href = paths.href(for: path, isCollection: false)
        if request.isEmpty {
            guard let token = LockTable.token(fromIf: head.headers["If"]),
                  let lock = await locks.refresh(token, on: path, timeout: timeout)
            else { return .error(.preconditionFailed) }
            return .xml(
                .okay,
                DAVXML.lockDiscovery(token: lock.token, href: href, timeout: timeout, depthInfinity: lock.isDeep)
            )
        }
        var status = HTTPStatus.okay
        if try await lookup(path) == nil {
            try await createEmptyFile(path)
            status = .created
        }
        let isDeep = head.headers["Depth"]?.trimmingCharacters(in: .whitespaces) != "0"
        let lock = await locks.lock(path, timeout: timeout, isDeep: isDeep)
        return .xml(
            status, DAVXML.lockDiscovery(token: lock.token, href: href, timeout: timeout, depthInfinity: isDeep),
            headers: HTTPHeaders([("Lock-Token", "<\(lock.token)>")])
        )
    }

    private func createEmptyFile(_ path: VFSPath) async throws {
        let target = try await requireParentFolder(of: path)
        if MetadataOverlay.owns(target.name) {
            guard await overlay.store(Data(), at: target) else { throw DAVRefusal(status: .insufficientStorage) }
            return
        }
        guard provider.capabilities.contains(.write) else { throw DAVRefusal(status: .forbidden) }
        try await provider.writeAll(target, data: Data(), options: WriteOptions(overwrite: false))
    }

    /// `UNLOCK`: always succeeds; an unknown token means the lock is already gone.
    func unlock(_ head: HTTPRequestHead) async -> HTTPResponse {
        guard let value = head.headers["Lock-Token"] else { return .error(.badRequest) }
        let token = value.trimmingCharacters(in: CharacterSet(charactersIn: " <>"))
        await locks.unlock(token)
        return .empty(.noContent)
    }

    /// `PROPPATCH`: dead properties aren't stored. Every property in the request is answered with
    /// 200, so clients that set cosmetic properties (Windows' timestamps, Office's metadata) carry
    /// on; nothing is written anywhere (ADR 0017).
    func propPatch(_ path: VFSPath, body: RequestBody) async throws -> HTTPResponse {
        let request = try await body.collect(limit: HTTPLimits.maxXMLBody)
        guard let item = try await lookup(path) else { return .error(.notFound) }
        guard let properties = PropPatchParser.properties(in: request) else { return .error(.badRequest) }
        let href = paths.href(for: item.path, isCollection: item.kind == .directory)
        return .xml(.multiStatus, DAVXML.propstat(href: href, properties: properties, status: .okay))
    }
}

/// Collects the names of the properties a `PROPPATCH` body sets or removes.
///
/// `XMLParser` reports through an Objective-C delegate object; parsing is synchronous, so the
/// delegate lives only for the duration of ``properties(in:)``.
final class PropPatchParser: NSObject, XMLParserDelegate {
    private var depthInProp = 0
    private var properties: [(namespace: String, name: String)] = []

    /// The properties named in `data`, or `nil` if it isn't a `propertyupdate` document.
    static func properties(in data: Data) -> [(namespace: String, name: String)]? {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        // No DTDs or external entities: an XML body must never make the server read files or the network.
        parser.shouldResolveExternalEntities = false
        let delegate = PropPatchParser()
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.properties
    }

    func parser(
        _: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName _: String?,
        attributes _: [String: String] = [:]
    ) {
        if depthInProp == 1 {
            properties.append((namespace: namespaceURI ?? "", name: elementName))
        }
        if depthInProp > 0 {
            depthInProp += 1
        } else if elementName == "prop", namespaceURI == "DAV:" {
            depthInProp = 1
        }
    }

    func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) {
        if depthInProp > 0 {
            depthInProp -= 1
        }
    }
}
