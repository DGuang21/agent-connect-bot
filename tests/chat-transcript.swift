import Foundation
struct Message: TranscriptItem {
    let id: String; let type: String; var turnID = "turn1"; var phase = ""
    var isActivity: Bool { !["user_message", "assistant_message"].contains(type) }
}
@main struct Tests {
    static func main() {
        typealias Block = TranscriptBlock<Message>
        let items = [Message(id: "user", type: "user_message"), Message(id: "intro", type: "assistant_message", phase: "commentary"), Message(id: "tool", type: "tool_call"), Message(id: "final", type: "assistant_message", phase: "final_answer"), Message(id: "end", type: "tool_call")]
        let blocks = Block.group(items)
        precondition(blocks.count == 2 && blocks[1].answer.map(\.id) == ["final"])
        precondition(blocks[1].activity.map(\.id) == ["intro", "tool", "end"])
        precondition(Set(blocks[1].answer.map(\.id) + blocks[1].activity.map(\.id)) == Set(items.dropFirst().map(\.id)))
        precondition(blocks[1].segments.map { $0.items.map(\.id) } == [["intro"], ["tool"], ["final"], ["end"]])
        precondition(blocks[1].segments.map(\.isActivity) == [false, true, false, true])
        let legacy = Block.group([Message(id: "progress", type: "assistant_message"), Message(id: "tool", type: "tool_call"), Message(id: "answer1", type: "assistant_message"), Message(id: "answer2", type: "assistant_message")])[0]
        precondition(legacy.answer.map(\.id) == ["progress", "answer1", "answer2"])
        precondition(legacy.segments.map { $0.items.map(\.id) } == [["progress"], ["tool"], ["answer1", "answer2"]])
        let trailingTool = Block.group([Message(id: "reply", type: "assistant_message"), Message(id: "tool", type: "tool_call")])[0]
        precondition(trailingTool.answer.map(\.id) == ["reply"] && !trailingTool.segments[0].isActivity)
        let interrupted = Block.group([Message(id: "note", type: "assistant_message", phase: "commentary"), Message(id: "tool", type: "tool_call")])[0]
        precondition(interrupted.segments[0].items[0].id == "note" && !interrupted.segments[0].isActivity)
        precondition(Block.group([Message(id: "a", type: "assistant_message", turnID: "old"), Message(id: "b", type: "assistant_message")]).count == 2)
        precondition(Block.group([Message(id: "a", type: "assistant_message", phase: "commentary")])[0].answer.isEmpty)
        precondition(Block.group(items + [Message(id: "next", type: "user_message")])[1].id == blocks[1].id)
        print("Transcript grouping passed: phased/legacy replies, chronological segments, no dropped content, stable IDs, turn boundaries")
    }
}
