import SwiftUI

struct CustomConversationGroup: Codable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var conversations: Set<String> = []
    static func load() -> [Self] { guard let data = UserDefaults.standard.data(forKey: "conversations.groups") else { return [] }; return (try? JSONDecoder().decode([Self].self, from: data)) ?? [] }
}
struct ListGroupKey: Equatable { let items: [String]; let updated: [String]; let pinned: Set<String>; let grouping: String; let day: Date }
struct ConversationListGroup: Identifiable {
    let id: String; let title: String; let detail: String; let items: [AgentConversation]
}
extension AppModel {
    func saveConversationGroups() { if let data = try? JSONEncoder().encode(customGroups) { UserDefaults.standard.set(data, forKey: "conversations.groups") } }
    func addConversationGroup(_ name: String, item: String? = nil) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        customGroups.append(.init(name: String(title.prefix(60)), conversations: item.map { [$0] } ?? [])); saveConversationGroups()
    }
    func toggleGroup(_ id: String, conversation: String) {
        guard let index = customGroups.firstIndex(where: { $0.id == id }) else { return }
        if customGroups[index].conversations.contains(conversation) { customGroups[index].conversations.remove(conversation) } else { customGroups[index].conversations.insert(conversation) }
        saveConversationGroups()
    }
    var listGroups: [ConversationListGroup] {
        let items = filtered, key = ListGroupKey(items: items.map(\.id), updated: items.map(\.updatedAt), pinned: pinnedIDs, grouping: conversationGrouping, day: Calendar.current.startOfDay(for: Date()))
        if let cached = listGroupCache, cached.key == key { return cached.groups }
        let groups = computeListGroups(items)
        listGroupCache = (key, groups); return groups
    }
    private func computeListGroups(_ items: [AgentConversation]) -> [ConversationListGroup] {
        let pinned = items.filter { pinnedIDs.contains($0.id) }, remaining = items.filter { !pinnedIDs.contains($0.id) }
        var groups: [ConversationListGroup] = pinned.isEmpty ? [] : [.init(id: "pinned", title: "置顶", detail: "", items: pinned)]
        if conversationGrouping == "device" {
            let byHost = Dictionary(grouping: remaining) { item -> String in
                guard let device = devices.first(where: { $0.id == item.deviceId }) else { return item.deviceId }
                return device.remoteId == "localhost" ? "local" : "remote:" + groupName(device).lowercased()
            }
            groups += byHost.map { key, rows in .init(id: "device:" + key, title: key == "local" ? "本机" : rows.first.flatMap { item in devices.first { $0.id == item.deviceId }.map { groupName($0) } } ?? "AI 直连", detail: "", items: rows) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        } else if conversationGrouping == "project" {
            // Different absolute paths with the same basename remain distinct projects.
            let grouped = Dictionary(grouping: remaining) { $0.cwd.isEmpty ? "" : $0.cwd }
            groups += grouped.map { path, rows in .init(id: "project:" + path, title: path.isEmpty ? "未指定项目" : URL(fileURLWithPath: path).lastPathComponent, detail: path, items: rows) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        } else {
            let calendar = Calendar.current, week = calendar.date(byAdding: .day, value: -7, to: Date()) ?? Date()
            let grouped = Dictionary(grouping: remaining) { item in calendar.isDateInToday(item.date) ? 0 : calendar.isDateInYesterday(item.date) ? 1 : item.date > week ? 2 : 3 }
            groups += ["今天", "昨天", "过去 7 天", "更早"].enumerated().compactMap { index, title in grouped[index].map { .init(id: "date:\(index)", title: title, detail: "", items: $0) } }
        }
        return groups
    }
}

struct ConversationLayoutMenu: View {
    @EnvironmentObject var model: AppModel
    @State private var managing = false
    var body: some View {
        Menu {
            Section("列表布局") {
                choice("合并显示", "merged")
                choice("按设备分组", "device")
                choice("按项目分组", "project")
            }
            Divider()
            Button("新建分组…", systemImage: "folder.badge.plus") { managing = true }
            if !model.customGroups.isEmpty { Button("管理分组…") { managing = true } }
        } label: { Image(systemName: "line.3.horizontal.decrease").font(.system(size: 13)).frame(width: 27, height: 27).foregroundStyle(.secondary).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("列表布局与自定义分组").accessibilityLabel("列表布局与分组").sheet(isPresented: $managing) { ConversationGroupManager() }
    }
    private func choice(_ title: String, _ value: String) -> some View {
        Button { model.conversationGrouping = value; UserDefaults.standard.set(value, forKey: "conversations.grouping") } label: { if model.conversationGrouping == value { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }
}

struct ConversationGroupManager: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var conversation: String? = nil
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text("对话分组").font(.title3.weight(.semibold)); Spacer(); QuietIconButton(symbol: "xmark", title: "关闭") { dismiss() } }
            HStack { TextField("新分组名称", text: $name).textFieldStyle(.roundedBorder).onSubmit(create); Button("创建", action: create).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            if !model.customGroups.isEmpty {
                ScrollView { VStack(spacing: 8) { ForEach($model.customGroups) { $group in
                    HStack { Image(systemName: "folder").foregroundStyle(Color.agentAccent); TextField("分组名称", text: $group.name).textFieldStyle(.plain).onSubmit { model.saveConversationGroups() }; Text("\(group.conversations.count)").font(.caption).foregroundStyle(.secondary); Button { let id = group.id; model.customGroups.removeAll { $0.id == id }; if model.scope == "group:" + id { model.scope = "all" }; model.saveConversationGroups() } label: { Image(systemName: "minus.circle").foregroundStyle(.secondary) }.buttonStyle(.plain).help("移除分组，保留对话") }.padding(10).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                } } }.frame(maxHeight: 260)
            }
            Text("在对话右键菜单中加入分组；同一对话可以属于多个分组。").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("完成") { model.saveConversationGroups(); dismiss() }.buttonStyle(.borderedProminent) }
        }.padding(22).frame(width: 400).onDisappear { model.saveConversationGroups() }
    }
    private func create() { guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }; model.addConversationGroup(name, item: conversation); name = ""; if conversation != nil { dismiss() } }
}

struct ConversationGroupMembership: View {
    @EnvironmentObject var model: AppModel
    let item: AgentConversation
    var body: some View {
        Menu("加入分组") {
            ForEach(model.customGroups) { group in
                Button { model.toggleGroup(group.id, conversation: item.id) } label: { if group.conversations.contains(item.id) { Label(group.name, systemImage: "checkmark") } else { Text(group.name) } }
            }
            if !model.customGroups.isEmpty { Divider() }
            Button("新建分组…") { model.groupConversationID = item.id; model.groupManagerPresented = true }
        }
    }
}
