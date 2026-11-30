import Foundation

/// Pure text helpers for chat chrome; kept free of SwiftUI so they can be tested alone.
enum ChatFormatting {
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
