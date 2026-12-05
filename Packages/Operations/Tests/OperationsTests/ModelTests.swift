import Core
import Operations
import Testing

struct UniqueNameTests {
    private func next(_ name: String, directory: Bool = false, taken: Set<String> = []) async -> String {
        await UniqueName.make(for: name, isDirectory: directory) { taken.contains($0) }
    }

    @Test func numbersGoBeforeTheExtension() async {
        #expect(await next("photo.jpg") == "photo 2.jpg")
        #expect(await next("photo.jpg", taken: ["photo 2.jpg", "photo 3.jpg"]) == "photo 4.jpg")
        #expect(await next("archive.tar.gz") == "archive.tar 2.gz")
    }

    @Test func foldersDotfilesAndPlainNamesHaveNoExtension() async {
        #expect(await next("my.folder", directory: true) == "my.folder 2")
        #expect(await next(".zshrc") == ".zshrc 2")
        #expect(await next("Makefile") == "Makefile 2")
        #expect(await next("odd.") == "odd. 2")
        #expect(await next("v1. draft") == "v1. draft 2")
    }

    @Test func continuesAnExistingSeries() async {
        #expect(await next("a 2.txt") == "a 3.txt")
        #expect(await next("a 2.txt", taken: ["a 3.txt"]) == "a 4.txt")
        #expect(await next("Report 2024") == "Report 2025")
        #expect(await next(" 5") == " 5 2", "a leading space is not a series")
    }
}

struct ProgressTests {
    @Test func fractionUsesBytesThenItems() {
        var progress = OperationProgress()
        #expect(progress.fractionCompleted == nil, "unknown while planning")
        progress.phase = .running
        progress.totalItems = 4
        progress.completedItems = 1
        #expect(progress.fractionCompleted == 0.25)
        progress.totalBytes = 200
        progress.completedBytes = 150
        #expect(progress.fractionCompleted == 0.75)
    }

    @Test func remainingTimeFromSpeed() {
        var progress = OperationProgress()
        progress.phase = .running
        progress.totalBytes = 1000
        progress.completedBytes = 400
        #expect(progress.estimatedTimeRemaining == nil)
        progress.bytesPerSecond = 200
        #expect(progress.estimatedTimeRemaining == .seconds(3))
    }

    @Test func folderAndFileCannotReplaceEachOther() throws {
        let file = try FileItem(path: VFSPath("/a"), kind: .file)
        let folder = try FileItem(path: VFSPath("/a"), kind: .directory)
        #expect(Conflict(source: file, existing: file).canReplace)
        #expect(!Conflict(source: file, existing: folder).canReplace)
        #expect(!Conflict(source: folder, existing: folder).canReplace)
    }
}
