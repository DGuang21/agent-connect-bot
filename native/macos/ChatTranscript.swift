import Foundation

protocol TranscriptItem: Identifiable where ID == String {
    var type: String { get }
    var turnID: String { get }
    var phase: String { get }
    var isActivity: Bool { get }
}
struct TranscriptSegment<Item: TranscriptItem>: Identifiable {
    var items: [Item]
    let isActivity: Bool
    var id: String { items[0].id }
}
struct TranscriptBlock<Item: TranscriptItem>: Identifiable {
    var items: [Item]
    var id: String { items[0].id }
    var isUser: Bool { items[0].type == "user_message" }
    private var hasFinal: Bool { items.contains { $0.type == "assistant_message" && $0.phase == "final_answer" && !$0.isActivity } }
    var answer: [Item] {
        guard !isUser else { return [] }
        let final = hasFinal
        // A trailing tool notification does not turn a visible reply into a log.
        return items.filter { $0.type == "assistant_message" && !$0.isActivity && (final ? $0.phase == "final_answer" : $0.phase != "commentary") }
    }
    var activity: [Item] {
        let ids = Set(answer.map(\.id))
        return items.filter { !ids.contains($0.id) }
    }
    /// The turn in the order it happened: replies and progress notes as prose, each
    /// run of consecutive tool steps as one activity segment between them.
    var segments: [TranscriptSegment<Item>] {
        var result: [TranscriptSegment<Item>] = []
        for item in items {
            let activity = item.isActivity
            if result.last?.isActivity == activity { result[result.count - 1].items.append(item) }
            else { result.append(.init(items: [item], isActivity: activity)) }
        }
        return result
    }
    static func group(_ messages: [Item]) -> [Self] {
        var result: [Self] = []
        for item in messages {
            // Results Agent Connect returned, and the reply to them, continue the Agent's previous block.
            if item.type != "user_message", let last = result.last, !last.isUser, last.items[0].turnID == item.turnID || item.type == "dispatch_result" || last.items.last?.type == "dispatch_result" {
                result[result.count - 1].items.append(item)
            } else { result.append(Self(items: [item])) }
        }
        return result
    }
}
