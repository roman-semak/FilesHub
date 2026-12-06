import Core
import Foundation
import Operations
import os
import VFS

/// Progress of a running compare, reported a few times per second.
public struct CompareProgress: Sendable, Equatable {
    /// Folder pairs listed so far.
    public var folders = 0
    /// Names compared so far.
    public var entries = 0
    /// Bytes read per side in content mode.
    public var bytes: Int64 = 0
    /// Where the compare is now.
    public var current = RelativePath.root

    /// Creates an empty progress.
    public init() {}
}

/// Compares two folder trees, on the same provider or on two different ones (M5 step A).
///
/// The walk lists both sides of each folder concurrently, matches names, and recurses into folders
/// present on both sides. It checks for cancellation between entries and inside content reads.
/// A subfolder that can't be listed becomes an ``CompareStatus/error(_:)`` entry; only the two
/// roots failing ends the compare with ``CompareError``.
public struct FolderComparer: Sendable {
    /// What to compare and how.
    public var options: CompareOptions

    static let logger = Logger(subsystem: "app.dualpane", category: "compare")

    /// Creates a comparer.
    public init(options: CompareOptions = CompareOptions()) {
        self.options = options
    }

    /// Compares `left` with `right`.
    ///
    /// - Parameter progress: called with running totals, throttled to about 10 calls per second.
    /// - Throws: ``CompareError`` when a root can't be listed or the folders overlap;
    ///   `CancellationError` when the task is cancelled.
    public func compare(
        _ left: Location,
        _ right: Location,
        progress: @escaping @Sendable (CompareProgress) -> Void = { _ in }
    ) async throws -> CompareResult {
        if left.provider.id == right.provider.id, left.path.hasPrefix(right.path) || right.path.hasPrefix(left.path) {
            throw CompareError.overlapping(left.path)
        }
        var walk = Walk(options: options, report: progress)
        let (leftItems, rightItems) = try await Self.listBoth(left.provider, left.path, right.provider, right.path)
        let entries = try await walk.compare(
            leftItems,
            rightItems,
            at: .root,
            left: left.provider,
            right: right.provider
        )
        walk.flush()
        return CompareResult(left: left, right: right, options: options, entries: entries)
    }

    /// Lists both folders at the same time. A failure says which side failed.
    static func listBoth(
        _ leftProvider: any FileSystemProvider,
        _ leftPath: VFSPath,
        _ rightProvider: any FileSystemProvider,
        _ rightPath: VFSPath
    ) async throws -> ([FileItem], [FileItem]) {
        async let leftItems = list(leftPath, in: leftProvider, side: .left)
        async let rightItems = list(rightPath, in: rightProvider, side: .right)
        let both = try await (leftItems, rightItems)
        // A cancelled stream just ends, so a cancelled listing would look like an empty folder.
        try Task.checkCancellation()
        return both
    }

    private static func list(
        _ path: VFSPath,
        in provider: any FileSystemProvider,
        side: CompareSide
    ) async throws -> [FileItem] {
        do {
            return try await provider.listAll(path)
        } catch let error as VFSError {
            if case .cancelled = error {
                throw CancellationError()
            }
            throw CompareError.cannotList(side, error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CompareError.cannotList(side, .underlying(path: path, error: error as NSError))
        }
    }
}
