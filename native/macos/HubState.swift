import Foundation

struct AgentAccount: Codable, Identifiable, Equatable { let id: String; let connected: Bool; let authorized: Bool; let error: String? }
struct RemoteDevice: Codable, Identifiable, Equatable {
    let id: String; let provider: String; let remoteId: String; let name: String; let status: String; let access: String; let loading: Bool; let error: String?; let syncedAt: String?
    var online: Bool { status == "online" }
    var admitted: Bool { access == "ready" }
    var accessLabel: String { admitted ? (provider == "codex" ? "已配对" : "已接入") : access == "pairing-required" ? "未配对" : "配对待核验" }
}
struct AgentConversation: Codable, Identifiable, Equatable {
    let id: String; let remoteId: String; let provider: String; let deviceId: String; let title: String; let preview: String; let cwd: String; let updatedAt: String; let isRunning: Bool; let needsAttention: Bool; let cached: Bool
    var unread: Bool? = nil
    var project: String { (cwd as NSString).lastPathComponent }
    var date: Date { ConversationDates.parse(updatedAt) }
}
// Sorting hundreds of rows used to invoke ICU parsing thousands of times on
// every device event. The bounded cache is also shared by grouping and labels.
enum ConversationDates {
    private static let cache: NSCache<NSString, NSDate> = { let c = NSCache<NSString, NSDate>(); c.countLimit = 8192; return c }()
    private static let lock = NSLock()
    private static let fractional: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let standard = ISO8601DateFormatter()
    static func parse(_ value: String) -> Date {
        if let date = cache.object(forKey: value as NSString) { return date as Date }
        lock.lock(); defer { lock.unlock() }
        let date = fractional.date(from: value) ?? standard.date(from: value) ?? .distantPast
        cache.setObject(date as NSDate, forKey: value as NSString); return date
    }
}
struct HubState: Codable { let accounts: [AgentAccount]; let devices: [RemoteDevice]; let sessions: [AgentConversation]; let hasMore: Bool; let refreshing: Bool }
