import Foundation

/// Pure text helpers for chat chrome; kept free of SwiftUI so they can be tested alone.
/// ISO-8601 host timestamps, parsed once per value.
enum ChatTimes {
    private static let fractional: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain = ISO8601DateFormatter()
    static func date(_ value: Any?) -> Date? {
        if let number = value as? NSNumber { let raw = number.doubleValue; return raw > 0 ? Date(timeIntervalSince1970: raw > 1e12 ? raw / 1000 : raw) : nil }
        guard let text = value as? String, !text.isEmpty else { return nil }
        // Every item of every turn carries two or three stamps, and each chat
        // push re-reads them; ISO8601DateFormatter (ICU) cost ~0.1 ms apiece.
        return utc(text) ?? fractional.date(from: text) ?? plain.date(from: text)
    }
    /// `YYYY-MM-DDTHH:MM:SS[.fff…](Z|±HH:MM)` without ICU; nil for anything else.
    static func utc(_ text: String) -> Date? {
        var digits = text.utf8.makeIterator()
        func number(_ count: Int) -> Int? {
            var value = 0
            for _ in 0..<count { guard let c = digits.next(), c >= 48, c <= 57 else { return nil }; value = value * 10 + Int(c - 48) }
            return value
        }
        func expect(_ byte: UInt8) -> Bool { digits.next() == byte }
        guard let year = number(4), expect(45), let month = number(2), expect(45), let day = number(2), let t = digits.next(), t == 84 || t == 116 || t == 32,
              let hour = number(2), expect(58), let minute = number(2), expect(58), let second = number(2),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else { return nil }
        var fraction = 0.0, scale = 0.1, next = digits.next()
        if next == 46 {
            next = digits.next()
            while let c = next, c >= 48, c <= 57 { fraction += Double(c - 48) * scale; scale /= 10; next = digits.next() }
        }
        var offset = 0
        switch next {
        case 90, 122: guard digits.next() == nil else { return nil }
        case 43, 45:
            guard let h = number(2) else { return nil }
            var m = 0
            if let c = digits.next() { if c == 58 { guard let v = number(2) else { return nil }; m = v } else { return nil } }
            guard digits.next() == nil else { return nil }
            offset = (h * 3600 + m * 60) * (next == 45 ? -1 : 1)
        default: return nil
        }
        // Days from civil (Howard Hinnant), proleptic Gregorian, UTC.
        let y = month <= 2 ? year - 1 : year, era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return Date(timeIntervalSince1970: Double(days * 86400 + hour * 3600 + minute * 60 + second - offset) + fraction)
    }
}
enum ChatFormatting {
    /// Kimi Code style durations: "820ms", "18s", "1m7s", "1h2m".
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        if seconds < 1 { return "\(Int((seconds * 1000).rounded()))ms" }
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m" + (total % 60 > 0 ? "\(total % 60)s" : "") }
        return "\(total / 3600)h" + (total % 3600 / 60 > 0 ? "\(total % 3600 / 60)m" : "")
    }
    nonisolated(unsafe) private static var stampFormatters: [String: DateFormatter] = [:]
    private static let stampLock = NSLock()
    /// "21:22" today, "11月30日 21:22" otherwise, in the calendar's time zone. Formatters are cached
    /// per zone and pattern: transcripts call this for every visible message.
    static func stamp(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let pattern = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "M月d日 HH:mm", key = calendar.timeZone.identifier + "|" + pattern
        stampLock.lock(); defer { stampLock.unlock() }
        if let formatter = stampFormatters[key] { return formatter.string(from: date) }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN"); formatter.timeZone = calendar.timeZone; formatter.dateFormat = pattern
        stampFormatters[key] = formatter
        return formatter.string(from: date)
    }
    /// Drop the login-shell wrapper Codex adds so the actual command is visible.
    static func displayCommand(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespaces)
        for prefix in ["/bin/zsh -lc ", "/bin/bash -lc ", "bash -lc ", "zsh -lc ", "/bin/sh -c ", "sh -c "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if let first = text.first, first == "\"" || first == "'" {
                text.removeFirst()
                if text.last == first { text.removeLast() }
            }
            break
        }
        return text
    }

    private static let time: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "HH:mm"; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日"; return f }()
    private static let year: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "yyyy/M/d"; return f }()
    /// Compact list-row timestamps: "刚刚", "5 分钟", "14:20", "昨天", "11月3日", "2025/11/3".
    static func relativeTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard date > .distantPast else { return "" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟" }
        if calendar.isDate(date, inSameDayAs: now) { return time.string(from: date) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "昨天" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) { return day.string(from: date) }
        return year.string(from: date)
    }
}
