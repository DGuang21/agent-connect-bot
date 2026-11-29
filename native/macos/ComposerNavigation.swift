import Foundation

// Only a leading slash token opens completion; paths and multiline prose stay text.
enum SlashInput {
    static func query(_ text: String) -> String? {
        guard text.hasPrefix("/"), !text.contains(where: { $0.isWhitespace }), !text.dropFirst().contains("/") else { return nil }
        return String(text.dropFirst()).lowercased()
    }
    static func parts(_ text: String) -> (command: String, argument: String)? {
        guard text.hasPrefix("/"), let first = text.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        return (String(first.dropFirst()).lowercased(), String(text.dropFirst(first.count)).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct PromptRecall {
    private(set) var index: Int?
    private var original = ""
    private var recalled = ""
    mutating func move(_ delta: Int, draft: String, messages: [String]) -> String? {
        guard !messages.isEmpty else { return nil }
        if index == nil {
            guard delta < 0, draft.isEmpty else { return nil }
            original = draft; index = messages.count
        } else if draft != recalled { reset(); return nil }
        let next = min(messages.count, max(0, (index ?? messages.count) + delta))
        if next == messages.count { let value = original; reset(); return value }
        index = next; recalled = messages[next]; return recalled
    }
    mutating func reset() { index = nil; original = ""; recalled = "" }
}
