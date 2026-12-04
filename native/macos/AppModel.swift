import SwiftUI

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
struct ChatMessage: Identifiable, Equatable, TranscriptItem {
    private static let attachmentPattern = try! NSRegularExpression(pattern: #"<attachment name=(\"(?:[^\"\\]|\\.)*\")>[\s\S]*?</attachment>"#)
    let artifacts: [ArtifactReference]
    let agentSteps: [HistoryLine]
    let historyKey: String
    let agentDescription: String
    let agentActivity: String
    let agentStatus: String
    let turnID: String; let phase: String
    let fileDiffs: [DiffFile]
    /// Agent Connect's own traffic, tagged by the host: dispatch requests an Agent wrote,
    /// results sent back to it, and the brief that opens a handed-off conversation.
    let dispatchRequests: [DispatchRequestView]
    let dispatchResult: DispatchResultView?
    let handoff: HandoffBrief?
    let id: String; let type: String; let text: String; let name: String; let input: String; let output: String; let running: Bool; let attachmentNames: [String]
    /// Host timestamps (Kimi `created_at`/`started_at`/`ended_at`, Codex turn times) and measured duration.
    let startedAt: Date?; let endedAt: Date?; let durationMs: Double?
    init(_ value: [String: Any], turn: String) {
        agentSteps = (value["agent_steps"] as? [[String: String]] ?? []).compactMap {
            guard let id = $0["id"], let title = $0["title"] else { return nil }
            let role = $0["role"] ?? (title == "回复" ? "assistant" : "tool")
            return HistoryLine(id: id, role: role, title: title, text: $0["text"] ?? "", input: $0["input"] ?? "")
        }
        historyKey = value["item_id"] as? String ?? turn
        agentDescription = value["agent_description"] as? String ?? ""
        agentActivity = value["agent_activity"] as? String ?? ""
        agentStatus = value["status"] as? String ?? ""
        turnID = turn; phase = value["phase"] as? String ?? ""
        startedAt = ChatTimes.date(value["started_at"]) ?? ChatTimes.date(value["created_at"])
        endedAt = ChatTimes.date(value["ended_at"])
        durationMs = (value["duration_ms"] as? NSNumber)?.doubleValue
        // Codex and Claude send structured changes; Kimi-style edit tools are derived from their arguments.
        if value["type"] as? String == "file_change" { fileDiffs = DiffFile.fromChanges(value["changes"] as? [[String: Any]] ?? []) }
        else if value["type"] as? String == "tool_call", value["status"] as? String != "running", let arguments = value["input"] as? [String: Any] { fileDiffs = DiffFile.fromToolCall(name: value["name"] as? String ?? "", input: arguments) }
        else { fileDiffs = [] }
        artifacts = ArtifactReference.extract(value)
        dispatchRequests = (value["dispatch_requests"] as? [[String: Any]] ?? []).map { DispatchRequestView(action: $0["action"] as? String ?? "", title: $0["title"] as? String ?? "", detail: $0["detail"] as? String ?? "") }
        dispatchResult = (value["dispatch_result"] as? [String: Any]).map { r in DispatchResultView(count: r["count"] as? Int ?? 0, failed: r["failed"] as? Int ?? 0, notes: (r["notes"] as? [[String: Any]] ?? []).map { .init(action: $0["action"] as? String ?? "", ok: $0["ok"] as? Bool ?? false, error: $0["error"] as? String ?? "") }) }
        handoff = (value["handoff"] as? [String: Any]).map { HandoffBrief(agent: $0["agent"] as? String ?? "", title: $0["title"] as? String ?? "", cwd: $0["cwd"] as? String ?? "", full: $0["mode"] as? String == "full") }
        id = turn + "/" + (value["item_id"] as? String ?? UUID().uuidString)
        // Results Agent Connect sent back belong to the Agent's turn, not to the person.
        type = value["context_kind"] as? String == "dispatch_result" ? "dispatch_result" : value["type"] as? String ?? "tool_call"
        let raw = value["text"] as? String ?? ""
        let regex = Self.attachmentPattern
        // Most items carry no attachment; skip both regex passes for them.
        let tagged = raw.contains("<attachment")
        let names = !tagged ? [] : regex.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)).compactMap { match -> String? in guard let range = Range(match.range(at: 1), in: raw), let data = String(raw[range]).data(using: .utf8) else { return nil }; return (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? String }
        attachmentNames = names + (value["attachments"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let withoutAttachments = tagged ? regex.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "") : raw
        text = type == "user_message" ? (withoutAttachments.contains("</") ? withoutAttachments.replacingOccurrences(of: "<(system-reminder|agent_connect_dispatch_context)>[\\s\\S]*?</\\1>", with: "", options: .regularExpression) : withoutAttachments).trimmingCharacters(in: .whitespacesAndNewlines) : raw; name = value["name"] as? String ?? "工具"
        // Kimi sends completed tool arguments as an `input` object, while
        // streaming inputs and the other adapters use `input_text`.
        if let arguments = value["input"], !(arguments is NSNull) {
            if let string = arguments as? String { input = string }
            else if let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys, .fragmentsAllowed]) { input = String(data: data, encoding: .utf8) ?? "" }
            else { input = value["input_text"] as? String ?? "" }
        } else { input = value["input_text"] as? String ?? "" }
        output = value["output"] as? String ?? ""; running = value["status"] as? String == "running"
    }
}
struct DispatchRequestView: Equatable { let action: String; let title: String; let detail: String }
struct DispatchResultView: Equatable {
    struct Note: Equatable { let action: String; let ok: Bool; let error: String }
    let count: Int; let failed: Int; let notes: [Note]
}
struct HandoffBrief: Equatable { let agent: String; let title: String; let cwd: String; let full: Bool }
struct TurnTime: Equatable { var started: Date?; var ended: Date?; var durationMs: Double? }
struct AgentInteraction: Identifiable { let id: String; let kind: String; let request: [String: Any] }
struct LoginPrompt { let provider: String; let code: String; let url: String }

/// The composer's live text. Only the composer observes it, so typing does not
/// re-render the transcript that observes `ConversationState`.
@MainActor @Observable final class DraftStore {
    var text = ""
}

/// Observable state of the selected conversation (messages, status, plan, diffs).
@MainActor @Observable final class ConversationState {
    var messages: [ChatMessage] = [] { didSet { chatBlocks = ChatBlock.group(messages); recountChanges() } }
    private(set) var chatBlocks: [ChatBlock] = []
    /// Distinct changed file paths across message changes and per-turn diffs.
    private(set) var changedFileCount = 0
    @ObservationIgnored private var turnDiffPaths = Set<String>()
    private func recountChanges() {
        var paths = turnDiffPaths
        for item in messages { for file in item.fileDiffs { paths.insert(file.path) } }
        if changedFileCount != paths.count { changedFileCount = paths.count }
    }
    /// When each turn started and finished, for "· 23s" durations and the reply's time stamp.
    var turnTimes: [String: TurnTime] = [:]
    var conversationModel: String = ""
    /// Reasoning level and permission the host reports as in effect for this conversation.
    var conversationEffort: String = ""
    var conversationPermission: String = ""
    var turnDiffs: [String: String] = [:] {
        didSet {
            turnDiffPaths = Set(turnDiffs.values.flatMap { DiffFile.parse($0).map(\.path) })
            recountChanges()
        }
    }
    var planSteps: [PlanStep] = []
    var goalSummary: String = ""
    var usageSummary: String = ""
    var contextUsage: ContextUsage? = nil
    var interactions: [AgentInteraction] = []
    var connection: String = ""
    let draftStore = DraftStore()
    var draft: String { get { draftStore.text } set { if draftStore.text != newValue { draftStore.text = newValue } } }
    var running: Bool = false
    var hasMoreHistory: Bool = false
    var olderBusy: Bool = false
}

@MainActor @Observable final class AppModel {
    var relay = RelayState()
    var preferences: [String: Any] = [:]
    var aiAccess: [String: Any] = [:]
    var dshRemote: [String: Any] = [:]
    var localAgents: [LocalAgent] = []
    var capabilities = AgentCapabilities()
    var composer = ComposerOptions()
    var excerptsByConversation = [String: [ChatExcerpt]]()
    var sideParent: String?
    /// The sub-agent shown in the right-hand panel (its `historyKey`), beside the conversation.
    var childPanel: String?
    var pendingHandoff: HandoffRequest?
    var handoffBusy = false
    var sideThreads = [String: SideThread]()
    var sideSessions = UserDefaults.standard.dictionary(forKey: "chat.sideSessions") as? [String: String] ?? [:]
    var composerFocusToken = 0
    var artifact: ArtifactPreview?
    var childHistoryFiles: [String: QoderChildFile] = [:]
    var artifactExpanded = false
    var showingStatistics = false
    var quotas: [DeviceQuota] = []
    var loadingQuotas = false
    var quotaError: String?
    var settingsTab = "devices"
    @ObservationIgnored private var composerDrafts: [String: ComposerOptions] = [:]
    var accounts: [AgentAccount] = []
    var devices: [RemoteDevice] = []
    var conversations: [AgentConversation] = []
    var customGroups = CustomConversationGroup.load()
    var conversationGrouping = ConversationGrouping(rawValue: UserDefaults.standard.string(forKey: "conversations.grouping") ?? "") ?? .merged {
        didSet { UserDefaults.standard.set(conversationGrouping.rawValue, forKey: "conversations.grouping") }
    }
    var groupEditor: CustomConversationGroup?
    var scope: String? = "all"
    var search = "" { didSet { scheduleSearch() } }
    // Debounced copy of `search` used for filtering, so typing stays responsive.
    private(set) var appliedSearch = ""
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    private func scheduleSearch() {
        searchTask?.cancel()
        let value = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { if !appliedSearch.isEmpty { appliedSearch = "" }; return }
        searchTask = Task { [weak self] in try? await Task.sleep(for: .milliseconds(150)); guard !Task.isCancelled, let self, self.appliedSearch != value else { return }; self.appliedSearch = value }
    }
    // Filtered rows cached against every input they depend on.
    @ObservationIgnored private var filterCache: (key: FilterKey, rows: [AgentConversation])?
    @ObservationIgnored var listGroupCache: (key: ListGroupKey, groups: [ConversationListGroup])?
    struct FilterKey: Equatable { let conversations: [AgentConversation]; let scope: String?; let query: String; let groups: [String: Set<String>]; let devices: [RemoteDevice]; let descriptions: [String: String]; let hostGroups: [String: String] }
    var focusSearch = false
    var compactConversationList = false
    private(set) var dualColumnMode = UserDefaults.standard.object(forKey: "layout.dualColumn") as? Bool ?? true
    var inspectorOpen = UserDefaults.standard.bool(forKey: "chat.inspector") {
        didSet { UserDefaults.standard.set(inspectorOpen, forKey: "chat.inspector") }
    }
    var selectedID: String?
    // Selected-conversation state lives in `chat`, so streaming updates only
    // re-render views observing it, not the sidebar or conversation list.
    let chat = ConversationState()
    var messages: [ChatMessage] { get { chat.messages } set { chat.messages = newValue } }
    var chatBlocks: [ChatBlock] { chat.chatBlocks }
    var conversationModel: String { get { chat.conversationModel } set { chat.conversationModel = newValue } }
    var conversationEffort: String { get { chat.conversationEffort } set { chat.conversationEffort = newValue } }
    var turnTimes: [String: TurnTime] { get { chat.turnTimes } set { chat.turnTimes = newValue } }
    var conversationPermission: String { get { chat.conversationPermission } set { chat.conversationPermission = newValue } }
    var turnDiffs: [String: String] { get { chat.turnDiffs } set { chat.turnDiffs = newValue } }
    var planSteps: [PlanStep] { get { chat.planSteps } set { chat.planSteps = newValue } }
    var goalSummary: String { get { chat.goalSummary } set { chat.goalSummary = newValue } }
    var usageSummary: String { get { chat.usageSummary } set { chat.usageSummary = newValue } }
    var contextUsage: ContextUsage? { get { chat.contextUsage } set { chat.contextUsage = newValue } }
    var interactions: [AgentInteraction] { get { chat.interactions } set { chat.interactions = newValue } }
    var connection: String { get { chat.connection } set { chat.connection = newValue } }
    var draft: String { get { chat.draft } set { chat.draft = newValue } }
    var draftStore: DraftStore { chat.draftStore }
    var running: Bool { get { chat.running } set { chat.running = newValue } }
    var hasMoreHistory: Bool { get { chat.hasMoreHistory } set { chat.hasMoreHistory = newValue } }
    var olderBusy: Bool { get { chat.olderBusy } set { chat.olderBusy = newValue } }
    @ObservationIgnored private var messageLookup: [String: ChatMessage] = [:]
    @ObservationIgnored private var recentChatMessages: [String: [ChatMessage]] = [:]
    @ObservationIgnored private var recentChatOrder: [String] = []
    var readSyncIssues: [String: String] = [:]
    var dispatchTasks: [DispatchTaskRecord] = []
    var sending = false
    var hasMore = false
    var refreshing = false
    var started = false
    var connectionsPresented = false
    var showingNewConversation = false
    var newTarget = ""
    var newProject = ""
    var newProjectDeviceID = ""
    var newDraft = ""
    var creatingConversation = false
    var newModel = ""
    var newEffort = ""
    var newDispatch = false
    var deviceFeatures: [String: DeviceFeatures] = [:]
    @ObservationIgnored var featureSessionDevices = Set<String>()
    var featureLoading = Set<String>()
    var stopping = false
    @ObservationIgnored private var lastInteractionKey = Data()
    var pinnedIDs = Set(UserDefaults.standard.stringArray(forKey: "conversations.pinned") ?? [])
    var unreadIDs = Set(UserDefaults.standard.stringArray(forKey: "inbox.unread") ?? [])
    @ObservationIgnored var seenDates = UserDefaults.standard.dictionary(forKey: "inbox.seen") as? [String: String] ?? [:]
    var hostGroups = UserDefaults.standard.dictionary(forKey: "devices.groups") as? [String: String] ?? [:]
    var conversationActions = Set<String>()
    var pendingConversationAction: ConversationAction?
    var renameValue = ""
    var managementNotice: String?
    var loginPrompt: LoginPrompt?
    var accountBusy: String?
    var error: String?
    var accountNotice: String?
    @ObservationIgnored private var drafts: [String: String] = [:]
    @ObservationIgnored private var messageIDs: [String: (String, String)] = [:]
    let host = ProtocolHost()
    let directAI = DirectAIStore()
    let statistics = TokenStatistics()
    let shells = LocalShellStore()
    var showingTerminal = false
    @ObservationIgnored private var deviceConversations: [AgentConversation] = []
    init() {
        host.event = { [weak self] kind, value in self?.receive(kind, value) }
        host.snapshot = { [weak self] state in self?.apply(state) }
        directAI.changed = { [weak self] in self?.mergeConversations() }
        directAI.usageRecorded = { [weak self] row in self?.statistics.ingest([row]) }
        directAI.invoke = { [weak self] name, arguments in guard let self else { throw appError("应用已关闭") }; var input = arguments; let source = input.removeValue(forKey: "_sourceConversation") as? String ?? ""; return try await self.host.call("dispatchTool", ["name": name, "arguments": input, "source": source]) }
        mergeConversations()
    }
    private func mergeConversations() {
        let next = (deviceConversations + directAI.summaries).sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        guard next != conversations else { return }
        conversations = next; reconcileInbox()
    }
    var selected: AgentConversation? { conversations.first { $0.id == selectedID } }
    var connectedDevices: [RemoteDevice] { devices.filter(\.admitted) }
    var onlineDevices: [RemoteDevice] { connectedDevices.filter { device in device.online && device.error == nil && accounts.contains { $0.id == device.provider && $0.connected && $0.authorized } }.sorted { $0.provider == $1.provider ? $0.name < $1.name : $0.provider < $1.provider } }
    var connectedAccounts: Int { Set(accounts.filter(\.connected).map { Self.brand($0.id) }).count }
    var filtered: [AgentConversation] {
        let key = FilterKey(conversations: conversations, scope: scope, query: appliedSearch, groups: Dictionary(uniqueKeysWithValues: customGroups.map { ($0.id, $0.conversations) }), devices: devices, descriptions: preferences["descriptions"] as? [String: String] ?? [:], hostGroups: hostGroups)
        if let cache = filterCache, cache.key == key { return cache.rows }
        let rows = computeFiltered(query: appliedSearch)
        filterCache = (key, rows); return rows
    }
    private func computeFiltered(query: String) -> [AgentConversation] {
        let names = Dictionary(devices.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let descriptions = preferences["descriptions"] as? [String: String] ?? [:]
        let hostDevices = scope?.hasPrefix("host:") == true ? Set(deviceGroups.first { $0.id == String(scope!.dropFirst(5)) }?.devices.map(\.id) ?? []) : []
        let members = currentCustomGroup?.conversations
        let workspaceItems = scope?.hasPrefix("workspace:") == true ? Set(workspaceChoices.first { $0.id == scope }?.items.map(\.id) ?? []) : []
        return conversations.filter { item in
            let matches: Bool
            switch scope ?? "all" {
            case "running": matches = item.isRunning
            case let value where value.hasPrefix("group:"): matches = members?.contains(item.id) == true
            case let value where value.hasPrefix("host:"): matches = hostDevices.contains(item.deviceId)
            case let value where value.hasPrefix("provider:"): matches = Self.brand(item.provider) == String(value.dropFirst(9))
            case let value where value.hasPrefix("device:"): matches = item.deviceId == String(value.dropFirst(7))
            case let value where value.hasPrefix("workspace:"): matches = workspaceItems.contains(item.id)
            default: matches = true
            }
            return matches && (query.isEmpty || [item.title, item.preview, item.cwd, item.provider, item.deviceId == "assistant" ? "AI 调度" : names[item.deviceId] ?? "远程设备", descriptions[item.deviceId] ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }
    var scopeTitle: String {
        switch scope ?? "all" {
        case "all": return "全部对话"
        case "running": return "进行中"
        case let value where value.hasPrefix("group:"): return customGroups.first { $0.id == String(value.dropFirst(6)) }?.name ?? "分组"
        case let value where value.hasPrefix("workspace:"): return workspaceChoices.first { $0.id == value }?.title ?? "工作区"
        case let value where value.hasPrefix("host:"): return deviceGroups.first { $0.id == String(value.dropFirst(5)) }?.name ?? "设备"
        case let value where value.hasPrefix("provider:"): return agentName(String(value.dropFirst(9)))
        case let value where value.hasPrefix("device:"): return deviceName(String(value.dropFirst(7)))
        default: return "全部对话"
        }
    }
    func deviceName(_ id: String) -> String { id == "assistant" ? "AI 调度" : devices.first { $0.id == id }?.name ?? "远程设备" }
    func agentName(_ id: String) -> String { ["assistant": "AI 调度", "codex": "Codex", "kimi": "Kimi Code", "claude": "Claude Code", "qoder": "Qoder 本机", "qoder-web": "Qoder 在线", "hermes": "Hermes", "openclaw": "OpenClaw", "deepseek": "DeepSeek Harness"][Self.brand(id)] ?? id }
    func start() async {
        guard !started else { return }; started = true
        statistics.start()
        do { _ = try await host.call("boot") } catch { self.error = error.localizedDescription }
    }
    /// Applies a list snapshot the protocol engine already decoded off the main thread.
    private func apply(_ state: HubState) {
        if accounts != state.accounts { accounts = state.accounts }
        if devices != state.devices { devices = state.devices }
        if deviceConversations != state.sessions { deviceConversations = state.sessions; mergeConversations() }
        if hasMore != state.hasMore { hasMore = state.hasMore }
        if refreshing != state.refreshing { refreshing = state.refreshing }
        for device in onlineDevices { loadDeviceOptions(device.id) }
        if let id = selectedID, !conversations.contains(where: { $0.id == id }) { select(nil) }
        if let scope, scope.hasPrefix("device:"), !connectedDevices.contains(where: { $0.id == String(scope.dropFirst(7)) }) { self.scope = "all" }
    }
    private func receive(_ kind: String, _ value: [String: Any]) {
        if kind == "sideChat" { receiveSide(value); return }
        if kind.hasPrefix("usage") { statistics.receive(kind, value); return }
        if kind == "deviceOptions", let id = value["id"] as? String, let data = try? JSONSerialization.data(withJSONObject: value), let options = try? JSONDecoder().decode(DeviceFeatures.self, from: data) { deviceFeatures[id] = options; return }
        if kind == "quotas", let data = try? JSONSerialization.data(withJSONObject: value["rows"] ?? []), let rows = try? JSONDecoder().decode([DeviceQuota].self, from: data) { quotas = rows; return }
        if kind == "relay", let data = try? JSONSerialization.data(withJSONObject: value), let state = try? JSONDecoder().decode(RelayState.self, from: data) { relay = state; return }
        if kind == "aiAccess" { aiAccess = value }
        else if kind == "settings" {
            dshRemote = value["dshRemote"] as? [String: Any] ?? [:]
            preferences = value["preferences"] as? [String: Any] ?? [:]; aiAccess = value["aiAccess"] as? [String: Any] ?? [:]
            if let data = try? JSONSerialization.data(withJSONObject: value["localAgents"] ?? []), let agents = try? JSONDecoder().decode([LocalAgent].self, from: data) { localAgents = agents }
        } else if kind == "dispatchTasks" {
            if let data = try? JSONSerialization.data(withJSONObject: value["rows"] ?? []), let rows = try? JSONDecoder().decode([DispatchTaskRecord].self, from: data) { dispatchTasks = rows }
        } else if kind == "chat", value["key"] as? String == selectedID {
            // Snapshots arrive up to 10× a second with mostly unchanged fields.
            // Assign only what changed so an idle conversation does not re-render.
            func assign<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) { if self[keyPath: path] != value { self[keyPath: path] = value } }
            assign(\.connection, value["status"] as? String ?? "")
            if let data = try? JSONSerialization.data(withJSONObject: value["capabilities"] ?? [:]), let caps = try? JSONDecoder().decode(AgentCapabilities.self, from: data) { assign(\.capabilities, caps) }
            let chat = value["conversation"] as? [String: Any] ?? [:], turns = chat["turns"] as? [[String: Any]] ?? []
            assign(\.conversationModel, chat["model"] as? String ?? "")
            assign(\.conversationEffort, chat["effort"] as? String ?? "")
            assign(\.conversationPermission, chat["permission"] as? String ?? "")
            let diffs = chat["diffs"] as? [String: String] ?? [:]; if diffs != turnDiffs { turnDiffs = diffs }
            assign(\.contextUsage, (try? JSONSerialization.data(withJSONObject: chat["context"] ?? [:])).flatMap { try? JSONDecoder().decode(ContextUsage.self, from: $0) })
            let plan = chat["plan"] as? [[String: Any]] ?? []
            assign(\.planSteps, plan.enumerated().map { PlanStep(id: $0.offset, text: $0.element["step"] as? String ?? $0.element["content"] as? String ?? "", status: $0.element["status"] as? String ?? "pending") })
            let goal = chat["goal"] as? [String: Any] ?? [:]
            assign(\.goalSummary, [goal["objective"] as? String, goal["status"] as? String].compactMap { $0 }.joined(separator: " · "))
            let usage = chat["usage"] as? [String: Any] ?? [:], total = usage["total"] as? [String: Any] ?? usage
            let summary: String
            if let tokens = total["totalTokens"] as? Int { summary = "\(tokens.formatted()) tokens" }
            else if let input = total["input_tokens"] as? Int, let output = total["output_tokens"] as? Int { summary = "输入 \(input.formatted()) · 输出 \(output.formatted()) tokens" }
            else if let tokens = total["contextTokens"] as? Int { summary = "上下文 \(tokens.formatted())" + ((total["maxContextTokens"] as? Int).map { " / " + $0.formatted() } ?? "") }
            else { summary = "" }
            assign(\.usageSummary, summary)
            var nextLookup: [String: ChatMessage] = [:], nextTurnTimes: [String: TurnTime] = [:]
            let nextMessages = turns.flatMap { t -> [ChatMessage] in
                let turn = t["turn_id"] as? String ?? ""
                nextTurnTimes[turn] = TurnTime(started: ChatTimes.date(t["started_at"]), ended: ChatTimes.date(t["ended_at"]), durationMs: (t["duration_ms"] as? NSNumber)?.doubleValue)
                return (t["items"] as? [[String: Any]] ?? []).compactMap { item in
                    let id = turn + "/" + (item["item_id"] as? String ?? "")
                    let message = item["native_ref"] as? Bool == true ? messageLookup[id] : ChatMessage(item, turn: turn)
                    if let message { nextLookup[message.id] = message }
                    return message
                }
            }
            messageLookup = nextLookup
            if nextTurnTimes != turnTimes { turnTimes = nextTurnTimes }
            if messages != nextMessages { messages = nextMessages }
            let wasRunning = running
            assign(\.running, turns.contains { $0["status"] as? String == "running" }); assign(\.hasMoreHistory, chat["hasMore"] as? Bool ?? false)
            if wasRunning && !running, let selected { markRead(selected) }
            let rawInteractions = chat["interactions"] as? [[String: Any]] ?? []
            let interactionKey = (try? JSONSerialization.data(withJSONObject: rawInteractions, options: [.sortedKeys])) ?? Data()
            if interactionKey != lastInteractionKey {
                lastInteractionKey = interactionKey
                interactions = rawInteractions.map { AgentInteraction(id: $0["interaction_id"] as? String ?? "", kind: $0["kind"] as? String ?? "", request: $0["request"] as? [String: Any] ?? [:]) }
            }
            if let error = chat["error"] as? String, self.error != error { self.error = error }
        } else if kind == "login" {
            accountBusy = nil
            if let failure = value["error"] as? String { error = failure; loginPrompt = nil }
            else if value["complete"] as? Bool == true {
                loginPrompt = nil
                let provider = value["provider"] as? String
                if provider == "qoder-web" {
                    accountNotice = "Qoder 在线已连接。"
                    showQoderSessions()
                } else {
                    accountNotice = provider == "codex" ? "账号已登录。Codex 主机需要逐台配对接入。" : provider == "qoder" ? "Qoder 本机已登录。" : "账号已连接，正在同步设备。"
                }
            }
            else { loginPrompt = LoginPrompt(provider: value["provider"] as? String ?? "", code: value["code"] as? String ?? "", url: value["url"] as? String ?? "") }
        } else if kind == "fatal" { error = value["message"] as? String }
    }
    func select(_ id: String?) {
        if id != nil { showingStatistics = false }
        if id != nil { showingNewConversation = false }
        if let item = conversations.first(where: { $0.id == id }) { markRead(item) }
        guard selectedID != id else { return }
        closeSideChat(); childPanel = nil
        childHistoryFiles = [:]
        artifact = nil; artifactExpanded = false
        contextUsage = nil; conversationModel = ""; conversationEffort = ""; conversationPermission = ""; turnDiffs = [:]; turnTimes = [:]
        if let old = selectedID {
            drafts[old] = draft; composerDrafts[old] = composer
            recentChatMessages[old] = messages; recentChatOrder.removeAll { $0 == old }; recentChatOrder.append(old)
            while recentChatOrder.count > 8 { recentChatMessages.removeValue(forKey: recentChatOrder.removeFirst()) }
        }
        selectedID = id; composer = id.flatMap { composerDrafts[$0] } ?? ComposerOptions(); capabilities = AgentCapabilities(); planSteps = []; goalSummary = ""; usageSummary = ""; draft = id.flatMap { drafts[$0] } ?? ""; messages = id.flatMap { recentChatMessages[$0] } ?? []; messageLookup = [:]; interactions = []; running = false; connection = messages.isEmpty ? "正在连接" : "正在同步"; error = nil; managementNotice = nil
        Task { do { _ = try await host.call("select", ["key": id?.hasPrefix("assistant:") == true ? "" : id ?? ""]) } catch { self.error = error.localizedDescription } }
    }
    func action(_ method: String, _ params: [String: Any] = [:]) {
        Task { do { _ = try await host.call(method, params) } catch { self.error = error.localizedDescription } }
    }
    func refreshQuotas() {
        guard !loadingQuotas else { return }; loadingQuotas = true; quotaError = nil
        Task {
            defer { loadingQuotas = false }
            do { _ = try await host.call("quotas", ["refresh": true]) }
            catch { quotaError = error.localizedDescription }
        }
    }
    func refresh() { error = nil; action("refresh") }
    func reconnect() { guard let selectedID else { return }; connection = "正在连接"; action("select", ["key": selectedID, "force": true]) }
    func more() {
        var params: [String: Any] = [:]
        if let scope, scope.hasPrefix("device:") { params["devices"] = [String(scope.dropFirst(7))] }
        else if let scope, scope.hasPrefix("provider:") { params["devices"] = devices.filter { Self.brand($0.provider) == String(scope.dropFirst(9)) }.map(\.id) }
        action("more", params)
    }
    func browse(_ scope: String) { self.scope = scope; compactConversationList = false; showingNewConversation = false; showingStatistics = false }
    func showQoderSessions() {
        connectionsPresented = false
        search = ""
        if selected?.provider != "qoder-web" { select(nil) }
        artifact = nil; artifactExpanded = false
        browse("provider:qoder-web")
    }
    func setDualColumnMode(_ enabled: Bool) {
        guard dualColumnMode != enabled else { return }
        dualColumnMode = enabled
        UserDefaults.standard.set(enabled, forKey: "layout.dualColumn")
        compactConversationList = false
        if enabled { scope = "all"; search = "" }
    }
    func newConversation() {
        showingStatistics = false
        if let selected, selected.provider != "assistant" { newTarget = selected.deviceId; newProject = selected.cwd; newProjectDeviceID = selected.deviceId }
        else if let id = selectedID, let chat = directAI.chat(id) { newTarget = "ai:" + chat.profileID; newProject = chat.project; newProjectDeviceID = chat.projectDeviceID ?? "" }
        newModel = composer.model; newEffort = composer.effort; newDispatch = false; artifact = nil; select(nil); showingNewConversation = true; error = nil
    }
    func submitNewConversation() {
        let prompt = newDraft.trimmingCharacters(in: .whitespacesAndNewlines), target = newTarget, cwd = newProject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !creatingConversation else { return }
        error = nil
        if target.hasPrefix("ai:") {
            do { let id = try directAI.create(profileID: String(target.dropFirst(3)), project: cwd, deviceID: newProjectDeviceID.isEmpty ? nil : newProjectDeviceID); scope = "all"; search = ""; select(id); newDraft = ""; directAI.send(prompt, to: id) }
            catch { self.error = error.localizedDescription }
            return
        }
        guard onlineDevices.contains(where: { $0.id == target }), cwd.hasPrefix("/") else { error = "请选择已连接的 Agent 与项目。"; return }
        let chosenModel = newModel, chosenEffort = newEffort, dispatch = newDispatch
        creatingConversation = true
        Task {
            defer { creatingConversation = false }
            do {
                guard let row = try await host.call("create", ["deviceId": target, "cwd": cwd, "model": chosenModel, "dispatch": dispatch]) as? [String: Any], let id = row["id"] as? String else { throw appError("创建对话未返回会话 ID") }
                scope = "all"; search = ""; select(id); composer.model = chosenModel; composer.effort = chosenEffort; draft = prompt; newDraft = ""; sending = true
                defer { sending = false }
                let messageID = UUID().uuidString
                var options: [String: Any] = chosenModel.isEmpty ? [:] : ["model": chosenModel]
                if !chosenEffort.isEmpty { options["effort"] = chosenEffort }
                messageIDs[id] = (prompt + (try jsonText(options)), messageID)
                _ = try await host.call("send", ["key": id, "text": prompt, "messageId": messageID, "options": options])
                messageIDs.removeValue(forKey: id); drafts[id] = ""; if selectedID == id { draft = "" }
            } catch { self.error = error.localizedDescription }
        }
    }
    func create(device: String, cwd: String) async -> Bool {
        do {
            let result = try await host.call("create", ["deviceId": device, "cwd": cwd]) as? [String: Any]
            if let id = result?["id"] as? String { scope = "all"; search = ""; select(id) }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func send() {
        let submitted = draft, excerpts = currentExcerpts
        let text = ChatExcerpt.prompt(submitted, excerpts: excerpts)
        guard let key = selectedID, !text.isEmpty, !sending, connection == "已连接" else { return }
        var options: [String: Any] = ["attachments": composer.attachments.map(\.payload)]
        if capabilities.plan { options["plan"] = composer.plan }
        if !composer.model.isEmpty { options["model"] = composer.model }
        if !composer.effort.isEmpty { options["effort"] = composer.effort }
        if !composer.mode.isEmpty { options["mode"] = composer.mode }
        if !composer.permission.isEmpty { options["permission"] = composer.permission }
        if capabilities.goal && !composer.goal.isEmpty { options["goal"] = composer.goal }
        if let skill = capabilities.skills.first(where: { $0.id == composer.skill }), let data = try? JSONEncoder().encode(skill), let value = try? JSONSerialization.jsonObject(with: data) { options["skill"] = value }
        let meaningful = options.filter { key, value in !(key == "plan" && value as? Bool == false) && !(key == "attachments" && (value as? [[String: Any]])?.isEmpty == true) }
        let fingerprint = text + ((try? jsonText(meaningful)) ?? "")
        let messageID = messageIDs[key].flatMap { $0.0 == fingerprint ? $0.1 : nil } ?? UUID().uuidString
        messageIDs[key] = (fingerprint, messageID); sending = true; error = nil
        Task {
            do {
                _ = try await host.call("send", ["key": key, "text": text, "messageId": messageID, "options": options])
                messageIDs.removeValue(forKey: key)
                finishSubmittedDraft(key, text: submitted, excerpts: excerpts)
                composerDrafts.removeValue(forKey: key)
                if selectedID == key { composer.attachments = []; composer.skill = ""; composer.goal = "" }
            }
            catch { self.error = error.localizedDescription }
            sending = false
        }
    }
    func finishSubmittedDraft(_ key: String, text: String, excerpts: [ChatExcerpt]) {
        removeExcerpts(excerpts, from: key)
        if drafts[key] == text { drafts.removeValue(forKey: key) }
        if selectedID == key && draft == text { draft = "" }
    }
    func older() {
        guard let key = selectedID else { return }; Task { _ = await loadOlder(key) }
    }
    func loadOlder(_ key: String) async -> Bool {
        guard selectedID == key, !olderBusy else { return false }; olderBusy = true
        defer { olderBusy = false }
        do { _ = try await host.call("older", ["key": key]); return true }
        catch { if selectedID == key { self.error = error.localizedDescription }; return false }
    }
    func accountAction(_ method: String, provider: String, code: String = "") {
        accountBusy = provider; error = nil; accountNotice = nil
        Task {
            do { _ = try await host.call(method, ["provider": provider, "code": code]); if method == "verify" { accountNotice = "本客户端验证完成。接下来用每台 Codex 主机自己的配对码逐台接入。" }; if method == "login" && provider == "qoder-web" { return } }
            catch { self.error = error.localizedDescription }
            accountBusy = nil
        }
    }
    func pairDevice(_ deviceID: String?, code: String) async -> Bool {
        accountBusy = "codex"; error = nil; accountNotice = nil
        defer { accountBusy = nil }
        do {
            let device = devices.first { $0.id == deviceID }
            let result = try await host.call("pair", ["code": code, "environmentId": device?.remoteId ?? ""]) as? [String: Any]
            let remoteID = result?["environment_id"] as? String
            let name = devices.first { $0.provider == "codex" && $0.remoteId == remoteID }?.name ?? "目标主机"
            accountNotice = "已配对 \(name)，其他 Codex 主机仍需各自配对。"
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func answer(_ interaction: AgentInteraction, _ body: [String: Any]) { guard let key = selectedID else { return }; action("answer", ["key": key, "interaction": interaction.id, "body": body]) }
}
