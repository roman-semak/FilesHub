import Core
import Foundation
import Testing
@testable import UI

struct RowPipelineTests {
    private static let names = ["file2", "file10", "File1", ".hidden", "Звіт", "звіт 2", "a", "b", "Ä", "z"]

    private func item(_ index: Int, size: Int64 = 1) throws -> FileItem {
        let name = "\(Self.names[index % Self.names.count])\(index / Self.names.count)"
        return try FileItem(path: VFSPath("/\(name)"), kind: index % 7 == 0 ? .directory : .file, size: size)
    }

    @Test func mergingEqualsFullSort() throws {
        let order = FileSortOrder()
        let all = try (0 ..< 300).map { try item($0) }
        let sortedHalf = order.sorted(Array(all.prefix(150)))
        #expect(order.merging(Array(all.suffix(150)), into: sortedHalf) == order.sorted(all))
        #expect(order.merging([], into: sortedHalf) == sortedHalf)
        #expect(order.merging(all, into: []) == order.sorted(all))
    }

    /// Incremental results must match a from-scratch sort after any mix of adds, replacements,
    /// removals, order changes and hidden toggles.
    @Test(arguments: 0 ..< 30)
    func incrementalRowsMatchFullSort(seed: Int) async throws {
        var generator = SeededGenerator(seed: UInt64(seed))
        let pipeline = RowPipeline()
        var model: [VFSPath: FileItem] = [:]
        let orders = [
            FileSortOrder(),
            FileSortOrder(key: .name, ascending: false),
            FileSortOrder(key: .size, ascending: true, foldersFirst: false),
        ]
        var order = orders[0]
        var showsHidden = false

        for _ in 0 ..< 25 {
            switch Int.random(in: 0 ..< 10, using: &generator) {
            case 0:
                order = orders.randomElement(using: &generator) ?? order
            case 1:
                showsHidden.toggle()
            case 2, 3:
                let removals = model.keys.filter { _ in Int.random(in: 0 ..< 4, using: &generator) == 0 }
                let upserts = try (0 ..< 5).map { _ in
                    try item(
                        Int.random(in: 0 ..< 80, using: &generator),
                        size: Int64.random(in: 0 ..< 9, using: &generator)
                    )
                }
                for path in removals {
                    model[path] = nil
                }
                for item in upserts {
                    model[item.path] = item
                }
                await pipeline.apply(upserts: upserts, removals: removals)
            default:
                let batch = try (0 ..< 20).map { _ in
                    try item(
                        Int.random(in: 0 ..< 80, using: &generator),
                        size: Int64.random(in: 0 ..< 9, using: &generator)
                    )
                }
                for item in batch {
                    model[item.path] = item
                }
                await pipeline.add(batch)
            }
            let result = await pipeline.makeRows(order: order, showsHidden: showsHidden)
            let expected = order.sorted(model.values.filter { showsHidden || !$0.isHidden })
            #expect(result.rows == expected)
        }
    }
}
