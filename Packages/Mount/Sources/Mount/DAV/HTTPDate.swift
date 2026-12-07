import Foundation

/// Date formats WebDAV uses: RFC 1123 for `getlastmodified` and HTTP headers, ISO 8601 for `creationdate`.
enum HTTPDate {
    /// `Sun, 06 Nov 1994 08:49:37 GMT`. `Date.FormatStyle` values are `Sendable`, unlike `DateFormatter`.
    static func string(from date: Date) -> String {
        date.formatted(rfc1123)
    }

    /// `1994-11-06T08:49:37Z`.
    static func iso8601(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static let rfc1123 = Date.VerbatimFormatStyle(
        format: """
        \(weekday: .abbreviated), \(day: .twoDigits) \(month: .abbreviated) \
        \(year: .padded(4)) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\
        \(minute: .twoDigits):\(second: .twoDigits) GMT
        """,
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: .gmt,
        calendar: Calendar(identifier: .gregorian)
    )
}
