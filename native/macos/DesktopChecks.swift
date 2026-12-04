import Foundation

enum DesktopChecks {
    static func run() {
        let excerpt = ChatExcerpt(text: "第一行\n\n第二行")
        let prompt = ChatExcerpt.prompt("问题", excerpts: [excerpt, ChatExcerpt(text: "another")])
        precondition(QuotedPrompt(prompt)?.original == "第一行\n\n第二行\n\nanother")
        precondition(QuotedPrompt(prompt)?.question == "问题" && QuotedPrompt("普通消息") == nil)
        precondition(ChatExcerpt.prompt("问题", excerpts: []) == "问题")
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
        let sampleURL = "https://qoder.com/m/sessions"
        for markdown in [true, false] {
            let linked = InlineMarkdownCache.render("会话 " + sampleURL, markdown: markdown)
            precondition(linked.runs.contains { $0.link?.absoluteString == sampleURL })
        }
        let explicit = InlineMarkdownCache.render("[会话](" + sampleURL + ") 和 `https://example.com`")
        precondition(explicit.runs.compactMap(\.link).map(\.absoluteString) == [sampleURL])
        let child = ChatMessage(["item_id": "agent/1", "type": "subagent", "agent_steps": [["id": "s", "title": "Read", "text": "ok"]]], turn: "t")
        precondition(child.isChildAgent && !child.isActivity && child.agentSteps.count == 1)
        do { try checkChildTranscript() } catch { preconditionFailure("Child transcript check failed: \(error)") }
        print((try? jsonText(["passed": true, "rows": values.count, "repeatedSorts": 3, "previousDateParsingMS": baseline.0 * 1000, "cachedDateParsingMS": cached.0 * 1000, "groupingAndAttachments": true])) ?? "{}"); exit(0)
    }
    private static func checkChildTranscript() throws {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let session = UUID().uuidString
        func row(_ agent: String, _ role: String, _ content: Any) throws -> String {
            try jsonText(["sessionId": session, "agentId": agent, "uuid": UUID().uuidString, "type": role, "message": ["content": content]])
        }
        let rows = try [
            row("a", "user", "检查文档"),
            row("b", "assistant", "Another child"),
            row("a", "assistant", [["type": "tool_use", "id": "tool", "name": "Read", "input": ["file": "example.md"]]]),
            row("a", "user", [["type": "tool_result", "tool_use_id": "tool", "content": "contents"]]),
            row("a", "assistant", [["type": "text", "text": "已完成"]])
        ]
        try Data(rows.joined(separator: "\n").utf8).write(to: url)
        let source = QoderChildFile(session: session, toolID: "parent", agentID: "a", name: "Reviewer", detail: "", url: url)
        let lines = try QoderSessions.childMessages(source)
        precondition(lines.map(\.role) == ["user", "tool", "tool", "assistant"])
        precondition(lines.map(\.text) == ["检查文档", "", "contents", "已完成"] && lines[1].input.contains("example.md"))
    }
}
