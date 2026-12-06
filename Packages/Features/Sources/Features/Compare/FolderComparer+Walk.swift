import Core
import Foundation
import Operations
import VFS

extension FolderComparer {
    /// The state of one compare run: options and running totals. A value type passed `inout`
    /// through the recursion, so no locks or actors are needed for the counters.
    struct Walk {
        let options: CompareOptions
        let report: @Sendable (CompareProgress) -> Void
        var progress = CompareProgress()
        private var lastReport = ContinuousClock.now

        init(options: CompareOptions, report: @escaping @Sendable (CompareProgress) -> Void) {
            self.options = options
            self.report = report
        }

        /// Compares the children of one folder pair, given both listings.
        mutating func compare(
            _ leftItems: [FileItem],
            _ rightItems: [FileItem],
            at folder: RelativePath,
            left: any FileSystemProvider,
            right: any FileSystemProvider
        ) async throws -> [CompareEntry] {
            progress.folders += 1
            let lefts = index(leftItems, in: folder)
            let rights = index(rightItems, in: folder)
            let names = Set(lefts.keys).union(rights.keys)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            var entries: [CompareEntry] = []
            entries.reserveCapacity(names.count)
            for name in names {
                try Task.checkCancellation()
                let path = folder.appending(name)
                progress.entries += 1
                progress.current = path
                tick()
                try await entries.append(entry(path, lefts[name], rights[name], left: left, right: right))
            }
            return entries
        }

        /// Items by name, without excluded and hidden ones. Names compare with Unicode canonical
        /// equivalence (Swift `String`), so an NFC name on a server matches the NFD name on disk.
        private func index(_ items: [FileItem], in folder: RelativePath) -> [String: FileItem] {
            var result: [String: FileItem] = [:]
            for item in items where !options.excludes(folder.appending(item.name), isHidden: item.isHidden) {
                result[item.name] = item
            }
            return result
        }

        private mutating func entry(
            _ path: RelativePath,
            _ leftItem: FileItem?,
            _ rightItem: FileItem?,
            left: any FileSystemProvider,
            right: any FileSystemProvider
        ) async throws -> CompareEntry {
            guard let leftItem, let rightItem else {
                return CompareEntry(
                    path: path,
                    left: leftItem,
                    right: rightItem,
                    status: leftItem == nil ? .rightOnly : .leftOnly
                )
            }
            let leftIsFolder = leftItem.kind == .directory
            guard leftIsFolder == (rightItem.kind == .directory) else {
                return CompareEntry(path: path, left: leftItem, right: rightItem, status: .typeMismatch)
            }
            guard leftIsFolder else {
                let status = try await compareFiles(
                    Location(left, leftItem.path),
                    Location(right, rightItem.path),
                    leftItem,
                    rightItem
                )
                return CompareEntry(path: path, left: leftItem, right: rightItem, status: status)
            }
            do {
                let (leftChildren, rightChildren) = try await FolderComparer.listBoth(
                    left,
                    leftItem.path,
                    right,
                    rightItem.path
                )
                let children = try await compare(leftChildren, rightChildren, at: path, left: left, right: right)
                let status: CompareStatus = children.allSatisfy { $0.status == .same } ? .same : .differs
                return CompareEntry(path: path, left: leftItem, right: rightItem, status: status, children: children)
            } catch let error as CompareError {
                FolderComparer.logger
                    .error("Compare: a folder can't be listed: \(error.localizedDescription, privacy: .private)")
                return CompareEntry(
                    path: path,
                    left: leftItem,
                    right: rightItem,
                    status: .error(error.localizedDescription)
                )
            }
        }

        // MARK: Files

        private mutating func compareFiles(
            _ left: Location,
            _ right: Location,
            _ leftItem: FileItem,
            _ rightItem: FileItem
        ) async throws -> CompareStatus {
            if leftItem.kind == .symlink || rightItem.kind == .symlink {
                guard leftItem.kind == rightItem.kind else { return .typeMismatch }
                // Links are never followed: equal when they point to the same place.
                return leftItem.symlinkTarget == rightItem.symlinkTarget ? .same : newerOrDiffers(leftItem, rightItem)
            }
            switch options.mode {
            case .nameOnly:
                return .same
            case .sizeAndDate:
                if let newer = newerSide(leftItem, rightItem) {
                    return newer
                }
                return leftItem.size == rightItem.size ? .same : .differs
            case .content:
                if let leftSize = leftItem.size, let rightSize = rightItem.size, leftSize != rightSize {
                    return newerOrDiffers(leftItem, rightItem)
                }
                do {
                    let equal = try await contentEqual(left, right)
                    return equal ? .same : newerOrDiffers(leftItem, rightItem)
                } catch is CancellationError {
                    throw CancellationError()
                } catch VFSError.cancelled {
                    throw CancellationError()
                } catch {
                    return .error(error.localizedDescription)
                }
            }
        }

        private mutating func contentEqual(_ left: Location, _ right: Location) async throws -> Bool {
            let before = progress.bytes
            var checked: Int64 = 0
            let equal = try await ContentComparer.equal(left, right) { bytes in
                checked = bytes
            }
            progress.bytes = before + checked
            tick()
            return equal
        }

        private func newerOrDiffers(_ leftItem: FileItem, _ rightItem: FileItem) -> CompareStatus {
            newerSide(leftItem, rightItem) ?? .differs
        }

        /// `leftNewer`/`rightNewer` when the dates differ by more than the tolerance, else `nil`
        /// (also when a side has no date).
        private func newerSide(_ leftItem: FileItem, _ rightItem: FileItem) -> CompareStatus? {
            guard let leftDate = leftItem.modified, let rightDate = rightItem.modified else { return nil }
            let delta = leftDate.timeIntervalSince(rightDate)
            guard abs(delta) > options.dateTolerance else { return nil }
            return delta > 0 ? .leftNewer : .rightNewer
        }

        // MARK: Progress

        private mutating func tick() {
            let now = ContinuousClock.now
            guard now - lastReport >= .milliseconds(100) else { return }
            lastReport = now
            report(progress)
        }

        /// Sends the final totals.
        func flush() {
            report(progress)
        }
    }
}
