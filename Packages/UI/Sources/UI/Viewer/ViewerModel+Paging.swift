import Features
import Foundation

/// Large text files and hex dumps show one window of the file at a time.
extension ViewerModel {
    /// Shows the next window of the file, if there is one.
    public func nextPage() async {
        guard let window, let file, window.upperBound < file.size else { return }
        await move { [self] in
            if mode == .hex {
                try await showHexWindow(at: window.upperBound)
            } else {
                try await showTextWindow(at: window.upperBound, trimStart: false)
            }
        }
    }

    /// Shows the window before the current one, if there is one.
    public func previousPage() async {
        guard let window, window.lowerBound > 0 else { return }
        await move { [self] in
            if mode == .hex {
                try await showHexWindow(at: max(0, window.lowerBound - Self.hexWindowSize))
            } else {
                try await showTextWindow(endingAt: window.lowerBound)
            }
        }
    }

    /// Jumps to a byte offset (0…size): the window that contains it.
    public func goToOffset(_ offset: Int64) async {
        guard let file else { return }
        let clamped = min(max(0, offset), max(0, file.size - 1))
        await move { [self] in
            if mode == .hex {
                let aligned = clamped / Self.hexWindowSize * Self.hexWindowSize
                try await showHexWindow(at: aligned)
            } else {
                // Near the end, start a whole window before it, so the last part isn't a lone line.
                let start = max(0, min(clamped, file.size - Self.textWindowSize))
                try await showTextWindow(at: start, trimStart: start > 0)
            }
        }
    }

    private func move(_ body: () async throws -> Void) async {
        isLoading = true
        do {
            try await body()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// Shows the hex dump of the window starting at `offset`.
    func showHexWindow(at offset: Int64) async throws {
        guard let file else { return }
        let range = offset ..< min(file.size, offset + Self.hexWindowSize)
        let bytes = try await file.reader.bytes(in: range)
        window = range.lowerBound ..< range.lowerBound + Int64(bytes.count)
        document = nil
        display(HexFormatter.format(bytes, offset: offset))
    }

    /// Shows the text window that starts at `offset` (moved forward to a whole line with `trimStart`).
    func showTextWindow(at offset: Int64, trimStart: Bool) async throws {
        guard let file, let encoding else { return }
        let range = offset ..< min(file.size, offset + Self.textWindowSize)
        let bytes = try await file.reader.bytes(in: range)
        let decoded = TextWindowDecoder.decode(
            bytes, at: offset, fileSize: file.size, encoding: encoding, trim: .init(start: trimStart, end: true)
        )
        show(decoded)
    }

    /// Shows the text window that ends exactly at `end` (the start of the current window).
    private func showTextWindow(endingAt end: Int64) async throws {
        guard let file, let encoding else { return }
        let start = max(0, end - Self.textWindowSize)
        let bytes = try await file.reader.bytes(in: start ..< end)
        let decoded = TextWindowDecoder.decode(
            bytes, at: start, fileSize: file.size, encoding: encoding, trim: .init(start: start > 0, end: false)
        )
        show(decoded)
    }

    private func show(_ decoded: TextWindow) {
        window = decoded.byteRange
        document = nil
        display(LineEnding.normalize(decoded.text))
    }
}
