import Core
import Foundation
import os
import VFS

/// Searches any ``FileSystemProvider`` by walking it: breadth-first, a few folder listings and file
/// reads at a time, cancellable at any point.
///
/// Folders that can't be listed and files that can't be read are skipped; only a failure to list
/// the root ends the search with an error. Symbolic links are not followed.
public struct TraversalSearchEngine: SearchEngine {
    /// Folder listings in flight at once.
    public let listingConcurrency: Int
    /// Content reads in flight at once.
    public let readConcurrency: Int
    /// Hits per streamed batch (a smaller batch goes out after ``flushInterval``).
    public let batchSize: Int
    /// Longest wait before found hits are streamed.
    public let flushInterval: Duration

    /// Creates an engine. Use lower concurrency for remote servers (each listing is a round trip,
    /// and servers limit parallel requests).
    public init(
        listingConcurrency: Int = 4,
        readConcurrency: Int = 4,
        batchSize: Int = 200,
        flushInterval: Duration = .milliseconds(150)
    ) {
        self.listingConcurrency = max(1, listingConcurrency)
        self.readConcurrency = max(1, readConcurrency)
        self.batchSize = batchSize
        self.flushInterval = flushInterval
    }

    public func search(
        _ query: SearchQuery, in provider: any FileSystemProvider
    ) -> AsyncThrowingStream<[SearchHit], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let plan = try SearchPlan(query)
                    var walk = TraversalWalk(plan: plan, provider: provider, engine: self)
                    try await walk.run { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // The consumer stopped iterating (sheet closed, new search): stop walking.
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// One run of the traversal. A struct with the queues as plain vars: only the run loop touches
/// them, and child tasks just return outcomes, so no locks or actors are needed.
private struct TraversalWalk {
    private enum Outcome: Sendable {
        case listed([FileItem], depth: Int)
        case unreadableFolder
        case scanned(SearchHit?)
    }

    private static let logger = Logger(subsystem: "app.dualpane", category: "search")

    let plan: SearchPlan
    let provider: any FileSystemProvider
    let engine: TraversalSearchEngine
    private var folders: [(path: VFSPath, depth: Int)] = []
    private var nextFolder = 0
    private var files: [FileItem] = []
    private var nextFile = 0
    private var listing = 0
    private var reading = 0
    private var hitCount = 0
    private var folderCount = 0

    init(plan: SearchPlan, provider: any FileSystemProvider, engine: TraversalSearchEngine) {
        self.plan = plan
        self.provider = provider
        self.engine = engine
        folders = [(plan.query.root, 0)]
    }

    mutating func run(emit: ([SearchHit]) -> Void) async throws {
        var batcher = HitBatcher(size: engine.batchSize, interval: engine.flushInterval)
        let started = ContinuousClock.now
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            while true {
                startWork(in: &group)
                guard let outcome = try await group.next() else { break }
                try Task.checkCancellation()
                handle(outcome, batcher: &batcher)
                if let batch = batcher.takeIfDue() {
                    emit(batch)
                }
            }
        }
        if let batch = batcher.takeAll() {
            emit(batch)
        }
        let (hits, listed, elapsed) = (hitCount, folderCount, ContinuousClock.now - started)
        Self.logger.info("Traversal search: \(hits) hits, \(listed) folders, \(elapsed)")
    }

    private mutating func startWork(in group: inout ThrowingTaskGroup<Outcome, Error>) {
        let provider = provider
        let plan = plan
        while listing < engine.listingConcurrency, nextFolder < folders.count {
            let (path, depth) = folders[nextFolder]
            nextFolder += 1
            folderCount += 1
            listing += 1
            group.addTask {
                do {
                    return try await .listed(provider.listAll(path), depth: depth)
                } catch {
                    // Only the root's failure is the user's problem; a locked subfolder is skipped.
                    if depth == 0 {
                        throw error
                    }
                    return .unreadableFolder
                }
            }
        }
        while reading < engine.readConcurrency, nextFile < files.count {
            let file = files[nextFile]
            nextFile += 1
            reading += 1
            group.addTask {
                await .scanned(plan.scanContent(of: file, on: provider).map { SearchHit(item: file, content: $0) })
            }
        }
        compactQueues()
    }

    private mutating func handle(_ outcome: Outcome, batcher: inout HitBatcher) {
        switch outcome {
        case let .listed(children, depth):
            listing -= 1
            for child in children {
                if plan.matchesMetadata(child) {
                    if plan.content == nil {
                        batcher.add(SearchHit(item: child))
                        hitCount += 1
                    } else if plan.fitsContentLimit(child) {
                        files.append(child)
                    }
                }
                if plan.shouldDescend(into: child, depth: depth + 1) {
                    folders.append((child.path, depth + 1))
                }
            }
        case .unreadableFolder:
            listing -= 1
        case let .scanned(hit):
            reading -= 1
            if let hit {
                batcher.add(hit)
                hitCount += 1
            }
        }
    }

    /// Drops handled queue entries now and then, so a huge tree doesn't keep every path in memory.
    private mutating func compactQueues() {
        if nextFolder > 4096, nextFolder * 2 > folders.count {
            folders.removeFirst(nextFolder)
            nextFolder = 0
        }
        if nextFile > 4096, nextFile * 2 > files.count {
            files.removeFirst(nextFile)
            nextFile = 0
        }
    }
}
