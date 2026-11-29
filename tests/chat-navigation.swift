import Foundation

@main struct ChatNavigationChecks {
    static func main() {
        precondition(SlashInput.query("/") == "")
        precondition(SlashInput.query("/MoDeL") == "model")
        precondition(SlashInput.query("/tmp/project") == nil)
        precondition(SlashInput.query("hello /model") == nil)
        precondition(SlashInput.query("/goal a task") == nil)
        precondition(SlashInput.parts("/goal 完成任务")?.argument == "完成任务")
        var history = PromptRecall()
        precondition(history.move(-1, draft: "unsent", messages: ["a", "b"]) == nil)
        precondition(history.move(-1, draft: "", messages: ["a", "b"]) == "b")
        precondition(history.move(-1, draft: "b", messages: ["a", "b"]) == "a")
        precondition(history.move(1, draft: "a", messages: ["a", "b"]) == "b")
        precondition(history.move(1, draft: "b", messages: ["a", "b"]) == "")
        _ = history.move(-1, draft: "", messages: ["a", "b"])
        precondition(history.move(-1, draft: "edited b", messages: ["a", "b"]) == nil)
        precondition(ChatMarkdownBlock.parse("before\n```swift\nlet x = 1\n```\nafter") == [.prose("before"), .code(language: "swift", text: "let x = 1", complete: true), .prose("after")])
        precondition(ChatMarkdownBlock.parse("````md\n```swift\na\n```\n````") == [.code(language: "md", text: "```swift\na\n```", complete: true)])
        precondition(ChatMarkdownBlock.parse("~~~js\nstream") == [.code(language: "js", text: "stream", complete: false)])
        precondition(ChatMarkdownBlock.parse("use ```inline``` here") == [.prose("use ```inline``` here")])
        print("Chat navigation and streaming Markdown checks passed")
    }
}
