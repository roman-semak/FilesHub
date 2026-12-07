/// A parsed `Range` request header (RFC 9110 §14.1.2). Only one range is served; a request for
/// several gets the whole file, which the RFC allows.
enum ByteRangeHeader: Equatable, Sendable {
    /// `bytes=a-b` or `bytes=a-`.
    case from(Int64, through: Int64?)
    /// `bytes=-n`: the last `n` bytes.
    case suffix(Int64)

    /// Parses the header value; `nil` for anything else (multiple ranges, other units, garbage).
    init?(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = trimmed.dropFirst(6)
        guard !spec.contains(","), let dash = spec.firstIndex(of: "-") else { return nil }
        let first = spec[..<dash].trimmingCharacters(in: .whitespaces)
        let last = spec[spec.index(after: dash)...].trimmingCharacters(in: .whitespaces)
        guard first.allSatisfy(\.isASCIIDigit), last.allSatisfy(\.isASCIIDigit),
              first.count <= 18, last.count <= 18
        else { return nil }
        if first.isEmpty {
            guard let count = Int64(last) else { return nil }
            self = .suffix(count)
        } else {
            guard let start = Int64(first) else { return nil }
            let end = last.isEmpty ? nil : Int64(last)
            if let end, end < start {
                return nil
            }
            self = .from(start, through: end)
        }
    }

    /// The byte range to send for a file of `size` bytes, or `nil` if it can't be satisfied (416).
    func resolve(size: Int64) -> Range<Int64>? {
        switch self {
        case let .from(start, end):
            guard start < size else { return nil }
            return start ..< min(size, (end ?? (size - 1)) + 1)
        case let .suffix(count):
            guard count > 0, size > 0 else { return nil }
            return max(0, size - count) ..< size
        }
    }
}
