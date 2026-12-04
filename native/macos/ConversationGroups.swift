import SwiftUI

struct CustomConversationGroup: Codable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var conversations: Set<String> = []
    static func load() -> [Self] { guard let data = UserDefaults.standard.data(forKey: "conversations.groups") else { return [] }; return (try? JSONDecoder().decode([Self].self, from: data)) ?? [] }
}
enum ConversationGrouping: String, CaseIterable, Identifiable {
    case merged, device, type, workspace = "project"
    var id: Self { self }
    var title: String {
        switch self { case .merged: "合并对话"; case .device: "设备"; case .type: "类型"; case .workspace: "工作区" }
    }
}

struct ListGroupKey: Equatable {
    let items: [AgentConversation]
    let devices: [RemoteDevice]
    let hostNames: [String: String]
    let pinned: Set<String>
    let grouping: ConversationGrouping
    let day: Date
}

private struct GroupHeading: Hashable {
    let id: String
    let title: String
    var detail = ""
}
struct ConversationListGroup: Identifiable {
    let id: String; let title: String; let detail: String; let items: [AgentConversation]
}
extension AppModel {
    func saveConversationGroups() { if let data = try? JSONEncoder().encode(customGroups) { UserDefaults.standard.set(data, forKey: "conversations.groups") } }
    var currentCustomGroup: CustomConversationGroup? {
        customGroups.first { scope == "group:" + $0.id }
    }
    func openConversationGroup(_ group: CustomConversationGroup) {
        search = ""
        browse("group:" + group.id)
    }
    func saveConversationGroup(_ group: CustomConversationGroup) {
        var saved = group
        saved.name = String(group.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !saved.name.isEmpty else { return }
        if let index = customGroups.firstIndex(where: { $0.id == saved.id }) { customGroups[index] = saved }
        else { customGroups.append(saved) }
        saveConversationGroups()
        openConversationGroup(saved)
    }
    func removeConversationGroup(_ group: CustomConversationGroup) {
        customGroups.removeAll { $0.id == group.id }
        if scope == "group:" + group.id { browse("all") }
        saveConversationGroups()
    }
    func toggleGroup(_ id: String, conversation: String) {
        guard let index = customGroups.firstIndex(where: { $0.id == id }) else { return }
        if customGroups[index].conversations.contains(conversation) { customGroups[index].conversations.remove(conversation) } else { customGroups[index].conversations.insert(conversation) }
        saveConversationGroups()
    }
    var listGroups: [ConversationListGroup] {
        let items = filtered
        let key = ListGroupKey(items: items, devices: devices, hostNames: hostGroups, pinned: pinnedIDs,
                               grouping: conversationGrouping, day: Calendar.current.startOfDay(for: Date()))
        if let cached = listGroupCache, cached.key == key { return cached.groups }
        let groups = computeListGroups(items, grouping: conversationGrouping)
        listGroupCache = (key, groups)
        return groups
    }
    var workspaceChoices: [ConversationListGroup] { computeListGroups(conversations, grouping: .workspace) }
    private func computeListGroups(_ items: [AgentConversation], grouping: ConversationGrouping) -> [ConversationListGroup] {
        if grouping == .merged {
            let pinned = items.filter { pinnedIDs.contains($0.id) }
            let remaining = items.filter { !pinnedIDs.contains($0.id) }
            let calendar = Calendar.current, week = calendar.date(byAdding: .day, value: -7, to: Date()) ?? Date()
            let byDate = Dictionary(grouping: remaining) { item in calendar.isDateInToday(item.date) ? 0 : calendar.isDateInYesterday(item.date) ? 1 : item.date > week ? 2 : 3 }
            var groups: [ConversationListGroup] = pinned.isEmpty ? [] : [.init(id: "pinned", title: "置顶", detail: "", items: pinned)]
            groups += ["今天", "昨天", "过去 7 天", "更早"].enumerated().compactMap { index, title in
                byDate[index].map { .init(id: "date:\(index)", title: title, detail: "", items: $0) }
            }
            return groups
        }
        let devicesByID = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hostNames = Dictionary(devices.map { (deviceGroupID($0), groupName($0)) }, uniquingKeysWith: { first, _ in first })
        let grouped = Dictionary(grouping: items) { item -> GroupHeading in
            if grouping == .type {
                let brand = Self.brand(item.provider)
                return GroupHeading(id: "type:" + brand, title: agentName(brand))
            }
            let device = devicesByID[item.deviceId]
            let host = device.map(deviceGroupID) ?? "device:" + item.deviceId
            let name = hostNames[host] ?? (item.deviceId == "assistant" ? "AI 调度" : item.deviceId)
            if grouping == .device { return GroupHeading(id: host, title: name) }
            let path = item.cwd
            let folder = path.replacingOccurrences(of: "\\", with: "/") as NSString
            return GroupHeading(id: "workspace:\(host.utf8.count):\(host)\(path)",
                                title: path.isEmpty ? "未指定工作区" : folder.lastPathComponent, detail: path.isEmpty ? name : name + " · " + path)
        }
        let titleCounts = Dictionary(grouping: grouped.keys, by: \.title)
        return grouped.map { heading, rows in
            let ordered = rows.filter { pinnedIDs.contains($0.id) } + rows.filter { !pinnedIDs.contains($0.id) }
            return ConversationListGroup(id: heading.id, title: heading.title,
                                         detail: (titleCounts[heading.title]?.count ?? 0) > 1 ? heading.detail : "", items: ordered)
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

struct ConversationLayoutMenu: View {
    @Environment(AppModel.self) var model
    var body: some View {
        Menu {
            Section("列表显示") {
                ForEach(ConversationGrouping.allCases) { mode in
                    MenuCheck(mode == .merged ? mode.title : "按" + mode.title, on: model.conversationGrouping == mode) {
                        model.conversationGrouping = mode
                        model.browse(model.scope ?? "all")
                    }
                }
            }
            Menu("筛选范围") { ConversationScopeChoices() }
            Divider()
            if !model.customGroups.isEmpty {
                Menu("我的分组") {
                    ForEach(model.customGroups) { group in
                        MenuCheck(group.name, on: model.scope == "group:" + group.id) { model.openConversationGroup(group) }
                    }
                }
            }
            Button("新建分组…", systemImage: "folder.badge.plus") { model.groupEditor = .init(name: "") }
            if let group = model.currentCustomGroup {
                Button("编辑当前分组…", systemImage: "pencil") { model.groupEditor = group }
            }
        } label: {
            Image(systemName: "slider.horizontal.3").font(.system(size: 12)).frame(width: 26, height: 26).foregroundStyle(.secondary)
        }.menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize()
            .help("对话列表设置").accessibilityLabel("对话列表设置").accessibilityIdentifier("conversation-list-settings")
    }
}

struct ConversationGroupEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var group: CustomConversationGroup
    @State private var query = ""
    @State private var selectedOnly = false
    @State private var confirmRemoval = false
    @State private var loadingMore = false
    @FocusState private var nameFocused: Bool

    private var existing: Bool { model.customGroups.contains { $0.id == group.id } }
    private func source(_ item: AgentConversation) -> String {
        let host = model.devices.first { $0.id == item.deviceId }.map(model.groupName) ?? model.deviceName(item.deviceId)
        return [model.agentName(item.provider), host, item.cwd].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var choices: [AgentConversation] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.conversations.filter { item in
            (!selectedOnly || group.conversations.contains(item.id)) &&
                (term.isEmpty || item.title.localizedCaseInsensitiveContains(term) || source(item).localizedCaseInsensitiveContains(term))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "编辑分组" : "新建分组").font(.title3.weight(.semibold))
            TextField("分组名称", text: $group.name).textFieldStyle(.roundedBorder).focused($nameFocused)
                .accessibilityIdentifier("group-name")
            HStack {
                TextField("搜索所有设备的对话、Agent 或工作区", text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("搜索分组候选对话")
                Toggle("只看已选", isOn: $selectedOnly).toggleStyle(.checkbox)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let items = choices
                    ForEach(items) { item in
                        Toggle(isOn: Binding(get: { group.conversations.contains(item.id) }, set: { include in
                            if include { group.conversations.insert(item.id) } else { group.conversations.remove(item.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title.isEmpty ? "新对话" : item.title).lineLimit(1)
                                Text(source(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.toggleStyle(.checkbox).padding(.horizontal, 4).padding(.vertical, 4)
                            .accessibilityIdentifier("group-member-" + item.id)
                    }
                    if items.isEmpty {
                        Text(selectedOnly && query.isEmpty ? "还没有可显示的已选对话" : "没有匹配的对话")
                            .font(.callout).foregroundStyle(.secondary).padding(.vertical, 10)
                    }
                    if model.hasMore {
                        Button(loadingMore ? "正在加载…" : "加载更多对话") {
                            loadingMore = true
                            Task {
                                defer { loadingMore = false }
                                do { _ = try await model.host.call("more", [:]) }
                                catch { model.error = error.localizedDescription }
                            }
                        }.disabled(loadingMore).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                }
            }
            Divider()
            HStack {
                if existing {
                    Button(role: .destructive) { confirmRemoval = true } label: { Image(systemName: "trash") }
                        .help("删除分组").accessibilityLabel("删除分组")
                }
                Text("已选 \(group.conversations.count) 条对话").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing ? "保存" : "创建分组") {
                    model.saveConversationGroup(group)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 480, height: 490)
            .onAppear { nameFocused = !existing }
            .alert("删除“\(group.name)”？", isPresented: $confirmRemoval) {
                Button("取消", role: .cancel) {}
                Button("删除分组", role: .destructive) { model.removeConversationGroup(group); dismiss() }
            } message: { Text("组内对话仍可在原设备和会话列表中查看。") }
    }
}

struct ConversationGroupMembership: View {
    @Environment(AppModel.self) var model
    let item: AgentConversation
    var body: some View {
        Menu("加入分组") {
            ForEach(model.customGroups) { group in
                MenuCheck(group.name, on: group.conversations.contains(item.id)) { model.toggleGroup(group.id, conversation: item.id) }
            }
            if !model.customGroups.isEmpty { Divider() }
            Button("新建分组…") { model.groupEditor = .init(name: "", conversations: [item.id]) }
        }
    }
}
