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
        print("Chat formatting passed: shell wrappers stripped, relative times for minutes, today, yesterday, this year, older")
    }
}
