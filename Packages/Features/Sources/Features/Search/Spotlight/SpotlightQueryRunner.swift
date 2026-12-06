import Foundation

/// One Spotlight result, copied out of `NSMetadataItem` (which isn't `Sendable`).
struct SpotlightRecord: Sendable {
    let path: String
    let isDirectory: Bool
    let size: Int64?
    let modified: Date?
    let created: Date?
}

/// Runs one `NSMetadataQuery` and streams its results.
///
/// `NSMetadataQuery` is a run-loop API: it must be started on a thread whose run loop keeps
/// running, and it posts its notifications there. Background tasks in Swift concurrency have no
/// run loop, so the query lives on the main actor (the main run loop always runs). Only cheap work
/// happens here, copying a few attributes per result; matching and filtering run in the caller's task.
@MainActor
final class SpotlightQueryRunner {
    private let query = NSMetadataQuery()
    private let continuation: AsyncThrowingStream<[SpotlightRecord], Error>.Continuation
    private var observers: [NSObjectProtocol] = []
    /// Results already streamed: by index while gathering, by path for the final pass.
    private var delivered = 0
    private var deliveredPaths: Set<String> = []

    private init(continuation: AsyncThrowingStream<[SpotlightRecord], Error>.Continuation) {
        self.continuation = continuation
    }

    /// Starts a query for `criteria` below `scope`. Results arrive while Spotlight gathers them;
    /// the stream finishes when gathering is done (live updates afterwards are not used).
    static func run(_ criteria: SpotlightCriteria, scope: URL) -> AsyncThrowingStream<[SpotlightRecord], Error> {
        let (stream, continuation) = AsyncThrowingStream<[SpotlightRecord], Error>.makeStream()
        let runner = SpotlightQueryRunner(continuation: continuation)
        // The runner keeps itself alive through this closure until the stream ends.
        continuation.onTermination = { _ in Task { @MainActor in runner.stop() } }
        runner.start(criteria.makePredicate(), scope: scope)
        return stream
    }

    private func start(_ predicate: NSPredicate, scope: URL) {
        query.predicate = predicate
        query.searchScopes = [scope]
        let center = NotificationCenter.default
        // `queue: .main` delivers on the main thread; `assumeIsolated` tells the compiler so.
        observers.append(center.addObserver(
            forName: .NSMetadataQueryGatheringProgress, object: query, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.drainNew() }
        })
        observers.append(center.addObserver(
            forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishGathering() }
        })
        if !query.start() {
            stop()
            continuation.finish(throwing: SearchError.indexUnavailable)
        }
    }

    /// Streams results appended since the last call.
    private func drainNew() {
        query.disableUpdates()
        defer { query.enableUpdates() }
        let count = query.resultCount
        guard count > delivered else { return }
        let records = (delivered ..< count).compactMap { record(at: $0) }
        delivered = count
        send(records)
    }

    /// A last pass over all results by path, in case Spotlight reordered them while gathering.
    private func finishGathering() {
        query.disableUpdates()
        let records = (0 ..< query.resultCount).compactMap { record(at: $0) }
        query.enableUpdates()
        send(records)
        stop()
        continuation.finish()
    }

    private func send(_ records: [SpotlightRecord]) {
        let fresh = records.filter { deliveredPaths.insert($0.path).inserted }
        if !fresh.isEmpty {
            continuation.yield(fresh)
        }
    }

    private func record(at index: Int) -> SpotlightRecord? {
        guard let item = query.result(at: index) as? NSMetadataItem,
              let path = item.value(forAttribute: NSMetadataItemPathKey) as? String
        else { return nil }
        let types = item.value(forAttribute: NSMetadataItemContentTypeTreeKey) as? [String] ?? []
        return SpotlightRecord(
            path: path,
            isDirectory: types.contains("public.directory"),
            size: (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value,
            modified: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
            created: item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date
        )
    }

    private func stop() {
        query.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}
