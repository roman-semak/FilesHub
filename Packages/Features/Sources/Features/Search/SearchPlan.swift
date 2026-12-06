import Core
import Foundation
import VFS

/// A ``SearchQuery`` with its patterns compiled, plus the decisions every engine shares:
/// what is a result, which folders to enter, which files to read.
struct SearchPlan: Sendable {
    let query: SearchQuery
    let name: NameMatcher
    let content: LineMatcher?
    let exclusions: NameMatcher?

    /// - Throws: ``SearchError/invalidPattern(_:reason:)``.
    init(_ query: SearchQuery) throws(SearchError) {
        self.query = query
        name = try NameMatcher(query.name)
        if let pattern = query.content, !pattern.text.isEmpty {
            content = try LineMatcher(pattern)
        } else {
            content = nil
        }
        exclusions = try NameMatcher.exclusions(query.filters.excludedNames)
    }

    private var filters: SearchFilters {
        query.filters
    }

    /// Hidden or excluded: neither a result nor searched inside.
    func isPruned(_ name: String, isHidden: Bool) -> Bool {
        (isHidden && !filters.includesHidden) || exclusions?.matches(name) == true
    }

    /// Whether to list `item`, found at `depth` (1 = a direct child of the root).
    /// Symbolic links are never followed, so a link loop can't make the search run forever.
    func shouldDescend(into item: FileItem, depth: Int) -> Bool {
        item.kind == .directory && !isPruned(item.name, isHidden: item.isHidden)
            && filters.maxDepth.map { depth < $0 } ?? true
    }

    /// Whether `item` is a result before looking at its content.
    func matchesMetadata(_ item: FileItem) -> Bool {
        guard !isPruned(item.name, isHidden: item.isHidden), name.matches(item.name), filters.accepts(item) else {
            return false
        }
        return content == nil || item.kind == .file
    }

    /// Whether a content candidate is small enough to read.
    func fitsContentLimit(_ item: FileItem) -> Bool {
        item.size.map { $0 <= filters.maxContentFileSize } ?? true
    }

    /// A result found by an index (which may ignore depth, hidden ancestors and exclusions):
    /// checks the path below the root and the metadata.
    func acceptsIndexed(_ item: FileItem) -> Bool {
        let root = query.root
        guard item.path.hasPrefix(root), item.path != root else { return false }
        let relative = item.path.components.dropFirst(root.components.count)
        if let maxDepth = filters.maxDepth, relative.count > maxDepth {
            return false
        }
        // Ancestors between the root and the item must not be hidden or excluded either.
        let ancestorsPruned = relative.dropLast().contains { isPruned($0, isHidden: $0.hasPrefix(".")) }
        return !ancestorsPruned && matchesMetadata(item)
    }

    /// Reads `file` and returns its first matching line, or `nil` (no match, binary, unreadable).
    func scanContent(of file: FileItem, on provider: any FileSystemProvider) async -> ContentMatch? {
        guard let content else { return nil }
        var scanner = LineScanner(matcher: content)
        var consumed: Int64 = 0
        do {
            // Leaving the loop early ends the read stream, which cancels the provider's transfer.
            for try await chunk in provider.read(file.path, range: nil) {
                switch scanner.feed(chunk) {
                case let .match(match): return match
                case .binary: return nil
                case .needMore: break
                }
                consumed += Int64(chunk.count)
                if consumed >= filters.maxContentFileSize {
                    break
                }
            }
        } catch {
            return nil
        }
        if case let .match(match) = scanner.finish() {
            return match
        }
        return nil
    }
}
