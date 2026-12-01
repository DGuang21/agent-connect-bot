import Foundation

@main struct ChatFormattingChecks {
    static func main() {
        precondition(ChatFormatting.displayCommand("/bin/zsh -lc \"rg --files native/macos | head -25\"") == "rg --files native/macos | head -25")
        precondition(ChatFormatting.displayCommand("/bin/zsh -lc 'npx expo install expo-file-system'") == "npx expo install expo-file-system")
        precondition(ChatFormatting.displayCommand("/bin/zsh -lc \"cat > /tmp/edit.py <<'PY'") == "cat > /tmp/edit.py <<'PY'")
        precondition(ChatFormatting.displayCommand("bash -lc ls") == "ls")
        precondition(ChatFormatting.displayCommand("git status --short") == "git status --short")
        precondition(ChatFormatting.displayCommand("") == "")

        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 15, minute: 0))!
        func ago(_ seconds: TimeInterval) -> String { ChatFormatting.relativeTime(now.addingTimeInterval(-seconds), now: now, calendar: calendar) }
        precondition(ago(10) == "刚刚")
        precondition(ago(5 * 60) == "5 分钟")
        precondition(ago(59 * 60) == "59 分钟")
        precondition(ChatFormatting.relativeTime(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9, minute: 5))!, now: now, calendar: calendar).hasSuffix(":05"))
        precondition(ChatFormatting.relativeTime(calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 23))!, now: now, calendar: calendar) == "昨天")
        precondition(ChatFormatting.relativeTime(calendar.date(from: DateComponents(year: 2026, month: 3, day: 2))!, now: now, calendar: calendar) == "3月2日")
        precondition(ChatFormatting.relativeTime(calendar.date(from: DateComponents(year: 2025, month: 3, day: 2))!, now: now, calendar: calendar) == "2025/3/2")
        precondition(ChatFormatting.relativeTime(.distantPast, now: now, calendar: calendar) == "")
        precondition(ChatFormatting.duration(0.82) == "820ms" && ChatFormatting.duration(18.2) == "18s" && ChatFormatting.duration(67) == "1m7s" && ChatFormatting.duration(120) == "2m" && ChatFormatting.duration(3720) == "1h2m")
        precondition(ChatTimes.date("2026-12-01T03:06:25.880Z") != nil && ChatTimes.date("2026-12-01T03:06:25Z") != nil && ChatTimes.date("") == nil && ChatTimes.date(nil) == nil)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for text in ["2026-12-01T03:06:25.880Z", "1999-02-28T23:59:59.5Z", "2024-02-29T12:00:00.000+08:00", "2026-01-01T00:00:00.123456Z"] {
            precondition(abs(ChatTimes.utc(text)!.timeIntervalSince(iso.date(from: text)!)) < 0.001, text)
        }
        precondition(ChatTimes.utc("2026-12-01T03:06:25Z") == ISO8601DateFormatter().date(from: "2026-12-01T03:06:25Z"))
        precondition(ChatTimes.utc("2026-12-01T03:06:25-05:30") == ISO8601DateFormatter().date(from: "2026-12-01T03:06:25-05:30"))
        precondition(ChatTimes.utc("2026-12-01") == nil && ChatTimes.utc("2026-13-01T00:00:00Z") == nil && ChatTimes.utc("2026-12-01T03:06:25Zx") == nil && ChatTimes.utc("yesterday") == nil)
        precondition(ChatTimes.date(NSNumber(value: 1795841304)) == Date(timeIntervalSince1970: 1795841304) && ChatTimes.date(NSNumber(value: 1795841304829.0)) == Date(timeIntervalSince1970: 1795841304.829))
        precondition(ChatFormatting.stamp(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9, minute: 5))!, now: now, calendar: calendar) == "09:05")
        print("Chat formatting passed: shell wrappers stripped, relative times, durations, host timestamps, clock stamps")
    }
}
