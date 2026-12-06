import Core
import Foundation
import os
import VFS

/// Searches the local disk with Spotlight (`NSMetadataQuery`), scoped to the query's folder.
///
/// The app creates it with the local provider's id and the mapping between paths and file URLs, so
/// this package never imports a concrete provider. Every Spotlight candidate is checked again by
/// ``SearchPlan`` (name, filters, depth, exclusions) and, for content searches, by reading the
/// file, which also yields the matching line for the preview.
public struct SpotlightSearchEngine: IndexedSearchEngine {
    private static let logger = Logger(subsystem: "app.dualpane", category: "search")

    private let providerID: ProviderID
    private let fileURL: @Sendable (VFSPath) -> URL?
    private let path: @Sendable (URL) -> VFSPath?
    private let isIndexed: @Sendable (URL) -> Bool
    private let readConcurrency: Int
    private let batchSize: Int

    /// - Parameters:
    ///   - providerID: the provider that is the local disk.
    ///   - fileURL: the file URL of a path on that provider.
    ///   - path: the provider path of a file URL.
    ///   - isIndexed: whether a folder is on an indexed volume (``SpotlightVolume/isIndexed(_:)``).
    public init(
        providerID: ProviderID,
        fileURL: @escaping @Sendable (VFSPath) -> URL?,
        path: @escaping @Sendable (URL) -> VFSPath?,
        isIndexed: @escaping @Sendable (URL) -> Bool = SpotlightVolume.isIndexed,
        readConcurrency: Int = 4,
        batchSize: Int = 200
    ) {
        self.providerID = providerID
        self.fileURL = fileURL
        self.path = path
        self.isIndexed = isIndexed
        self.readConcurrency = max(1, readConcurrency)
        self.batchSize = batchSize
    }

    public func covers(_ provider: any FileSystemProvider) -> Bool {
        provider.id == providerID
    }

    public func unavailability(for query: SearchQuery) async -> IndexFallbackReason? {
        if let reason = SpotlightCriteria.fallbackReason(for: query) {
            return reason
        }
        guard let url = fileURL(query.root), isIndexed(url) else { return .notIndexed }
        return nil
    }

    public func search(
        _ query: SearchQuery, in provider: any FileSystemProvider
    ) -> AsyncThrowingStream<[SearchHit], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(query, provider: provider) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        _ query: SearchQuery, provider: any FileSystemProvider, emit: ([SearchHit]) -> Void
    ) async throws {
        let plan = try SearchPlan(query)
        guard let scope = fileURL(query.root) else { throw SearchError.indexUnavailable }
        // Spotlight reports real paths (/private/tmp, not /tmp); results are mapped back below the root.
        let realRoot = path(scope.resolvingSymlinksInPath()) ?? query.root
        let records = await SpotlightQueryRunner.run(SpotlightCriteria(query), scope: scope)
        var batcher = HitBatcher(size: batchSize, interval: .milliseconds(150))
        var count = 0
        for try await batch in records {
            let candidates = batch.compactMap { item(for: $0, root: query.root, realRoot: realRoot) }
                .filter(plan.acceptsIndexed)
            let hits = plan.content == nil
                ? candidates.map { SearchHit(item: $0) }
                : await verifyContent(candidates.filter(plan.fitsContentLimit), plan: plan, provider: provider)
            hits.forEach { batcher.add($0) }
            count += hits.count
            if let due = batcher.takeIfDue() {
                emit(due)
            }
        }
        if let rest = batcher.takeAll() {
            emit(rest)
        }
        Self.logger.info("Spotlight search: \(count) hits")
    }

    private func item(for record: SpotlightRecord, root: VFSPath, realRoot: VFSPath) -> FileItem? {
        guard var itemPath = path(URL(fileURLWithPath: record.path)) else { return nil }
        if !itemPath.hasPrefix(root), itemPath.hasPrefix(realRoot) {
            var mapped = root
            for component in itemPath.components.dropFirst(realRoot.components.count) {
                guard let next = try? mapped.appending(component) else { return nil }
                mapped = next
            }
            itemPath = mapped
        }
        return FileItem(
            path: itemPath,
            kind: record.isDirectory ? .directory : .file,
            size: record.isDirectory ? nil : record.size,
            modified: record.modified,
            created: record.created
        )
    }

    /// Reads candidates a few at a time and keeps those whose content really matches.
    private func verifyContent(
        _ files: [FileItem], plan: SearchPlan, provider: any FileSystemProvider
    ) async -> [SearchHit] {
        await withTaskGroup(of: SearchHit?.self) { group in
            var hits: [SearchHit] = []
            var next = 0
            while next < min(readConcurrency, files.count) {
                let file = files[next]
                group
                    .addTask {
                        await plan.scanContent(of: file, on: provider).map { SearchHit(item: file, content: $0) }
                    }
                next += 1
            }
            for await hit in group {
                if let hit {
                    hits.append(hit)
                }
                if next < files.count, !Task.isCancelled {
                    let file = files[next]
                    group.addTask {
                        await plan.scanContent(of: file, on: provider).map { SearchHit(item: file, content: $0) }
                    }
                    next += 1
                }
            }
            return hits
        }
    }
}
