import Foundation

enum TextNormalizer {
    static func normalizeEnglish(_ value: String) -> String {
        normalize(value).lowercased()
    }

    static func normalizeKorean(_ value: String) -> String {
        normalize(value)
    }

    private static func normalize(_ value: String) -> String {
        let stripped = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: .punctuationCharacters)
        return stripped
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

struct SeoulCalendar {
    private static var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    /// `yyyy-MM-dd` in Asia/Seoul. Session generation calls this for every
    /// word, so it pads by hand: `String(format:)` cost ~4 µs a call.
    static func day(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return zeroPadded(components.year ?? 0, width: 4)
            + "-" + zeroPadded(components.month ?? 0, width: 2)
            + "-" + zeroPadded(components.day ?? 0, width: 2)
    }

    private static func zeroPadded(_ value: Int, width: Int) -> String {
        let digits = String(value)
        guard digits.count < width else { return digits }
        return String(repeating: "0", count: width - digits.count) + digits
    }

    static func daysAgo(_ count: Int, from date: Date) -> Date {
        calendar.date(byAdding: .day, value: -count, to: date) ?? date
    }

    /// Midnights in Asia/Seoul between two moments; 0 on the same day.
    static func dayCount(from start: Date, to end: Date) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: start),
            to: calendar.startOfDay(for: end)
        ).day ?? 0
    }
}

