import Foundation

enum DesktopChecks {
    static func run() {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        let values = (0..<1000).map { formatter.string(from: Date(timeIntervalSince1970: 1_700_000_000 + Double(($0 * 137) % 1000))) }
        precondition(ConversationDates.parse("2023-11-14T22:13:20Z") == ConversationDates.parse("2023-11-14T22:13:20.000Z"))
        precondition(ConversationDates.parse("invalid") == .distantPast)
        func measure(_ parse: (String) -> Date) -> (Double, [String]) {
            let start = Date(); var result: [String] = []
            for _ in 0..<3 { result = values.sorted { parse($0) > parse($1) } }
            return (Date().timeIntervalSince(start), result)
        }
        let baseline = measure { formatter.date(from: $0) ?? plain.date(from: $0) ?? .distantPast }
        let cached = measure(ConversationDates.parse)
        precondition(baseline.1 == cached.1)
        let user = ChatMessage(["item_id": "u", "type": "user_message", "text": "hello"], turn: "t")
        let tool = ChatMessage(["item_id": "tool", "type": "tool_call", "name": "read"], turn: "t")
        let reasoning = ChatMessage(["item_id": "r", "type": "reasoning", "text": "thinking"], turn: "t")
        let answer = ChatMessage(["item_id": "a", "type": "assistant_message", "text": "done"], turn: "t")
        let groups = ChatBlock.group([user, tool, reasoning, answer])
        precondition(groups.count == 2 && groups[1].activity.count == 2 && groups[1].answer == [answer])
        let attachment = ChatMessage(["item_id": "f", "type": "user_message", "text": "question<attachment name=\"example.txt\">content</attachment>"], turn: "t")
        precondition(attachment.text == "question" && attachment.attachmentNames == ["example.txt"])
        let kimiTool = ChatMessage(["item_id": "kt", "type": "tool_call", "name": "Bash", "input": ["command": "pwd"], "input_text": "partial"], turn: "t")
        precondition(kimiTool.input == "{\"command\":\"pwd\"}" && kimiTool.activitySummary == "pwd")
        let streamingTool = ChatMessage(["item_id": "st", "type": "tool_call", "input_text": "{\"command\":"], turn: "t")
        precondition(streamingTool.input == "{\"command\":")
        print((try? jsonText(["passed": true, "rows": values.count, "repeatedSorts": 3, "previousDateParsingMS": baseline.0 * 1000, "cachedDateParsingMS": cached.0 * 1000, "groupingAndAttachments": true])) ?? "{}"); exit(0)
    }
}
