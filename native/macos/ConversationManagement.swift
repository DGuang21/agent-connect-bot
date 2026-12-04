import SwiftUI
import AppKit

struct DeviceDefaults: Codable { var model: String?; var effort: String?; var permission: String? }
struct DeviceFeatures: Codable {
    var actions: [String] = []
    var models: [AgentOption] = []
    /// What a new conversation on this host starts with (Kimi `/api/v1/config`, Codex's default model).
    var defaults: DeviceDefaults?
    var workspace = false
    var dispatch = false
    var note: String?
}
struct ConversationAction: Identifiable { let item: AgentConversation; let action: String; var id: String { item.id + action } }
struct DeviceGroup: Identifiable { let id: String; let name: String; let local: Bool; let devices: [RemoteDevice]; var online: Bool { devices.contains(where: \.online) } }
/// A menu item with the native macOS check mark (an image label is treated as an icon, not a state).
struct FlatMenuChoice: View {
    let title: String
    let value: String
    @Binding var selection: String
    var body: some View { MenuCheck(title, on: selection == value) { selection = value } }
}
/// Models grouped by provider when the host reports several; a single unnamed group
/// (Codex) stays a flat list instead of an empty, untitled section.
struct ModelMenuSections: View {
    let models: [AgentOption]
    @Binding var selection: String
    /// The model the conversation (or host) currently uses, marked "· 当前".
    var current = ""
    var body: some View {
        let groups = models.byGroup
        if groups.count <= 1 {
            Section("模型") { ForEach(models) { row($0) } }
        } else {
            ForEach(groups, id: \.group) { section in
                Section(section.group.isEmpty ? "其他" : modelGroupTitle(section.group)) { ForEach(section.models) { row($0) } }
            }
        }
    }
    private func row(_ option: AgentOption) -> some View {
        MenuCheck(option.name + (option.id == current ? " · 当前" : ""), on: selection == option.id) { selection = option.id }
    }
}
struct MenuCheck: View {
    let title: String
    let on: Bool
    let action: () -> Void
    init(_ title: String, on: Bool, action: @escaping () -> Void) { self.title = title; self.on = on; self.action = action }
    var body: some View { Toggle(title, isOn: Binding(get: { on }, set: { _ in action() })) }
}

extension AppModel {
    var availableModels: [AgentOption] { capabilities.models.isEmpty ? selected.flatMap { deviceFeatures[$0.deviceId]?.models } ?? [] : capabilities.models }
    func togglePinned(_ item: AgentConversation) {
        if pinnedIDs.contains(item.id) { pinnedIDs.remove(item.id) } else { pinnedIDs.insert(item.id) }
        UserDefaults.standard.set(Array(pinnedIDs), forKey: "conversations.pinned")
    }
    func reconcileInbox() {
        var nextUnread = unreadIDs, nextSeen = seenDates
        for row in conversations {
            if let unread = row.unread { if unread { nextUnread.insert(row.id) } else { nextUnread.remove(row.id); if selectedID == row.id { nextSeen[row.id] = row.updatedAt } } }
            else if selectedID == row.id { if !nextUnread.contains(row.id) { nextSeen[row.id] = row.updatedAt } }
            else if let seen = nextSeen[row.id], seen != row.updatedAt, !row.isRunning { nextUnread.insert(row.id) }
            else if nextSeen[row.id] == nil { nextSeen[row.id] = row.updatedAt }
        }
        guard nextUnread != unreadIDs || nextSeen != seenDates else { return }
        if nextUnread != unreadIDs { unreadIDs = nextUnread }; seenDates = nextSeen
        saveInbox()
    }
    func saveInbox() { UserDefaults.standard.set(seenDates, forKey: "inbox.seen"); UserDefaults.standard.set(Array(unreadIDs), forKey: "inbox.unread") }
    func markRead(_ item: AgentConversation, read: Bool = true) {
        if read { if unreadIDs.contains(item.id) { unreadIDs.remove(item.id) }; seenDates[item.id] = item.updatedAt } else if !unreadIDs.contains(item.id) { unreadIDs.insert(item.id) }
        saveInbox()
        guard item.provider != "assistant" else { return }
        Task {
            do { _ = try await host.call("readState", ["key": item.id, "read": read]); readSyncIssues.removeValue(forKey: item.id) }
            catch { readSyncIssues[item.id] = error.localizedDescription }
        }
    }
    func retryReadSync(_ item: AgentConversation) {
        Task {
            do { _ = try await host.call("readState", ["key": item.id, "read": true, "refresh": true]); readSyncIssues.removeValue(forKey: item.id) }
            catch { readSyncIssues[item.id] = error.localizedDescription }
        }
    }
    func loadDeviceOptions(_ id: String, force: Bool = false) {
        let hasSession = conversations.contains { $0.deviceId == id && !$0.cached }
        let retryWithSession = hasSession && !featureSessionDevices.contains(id) && deviceFeatures[id]?.models.isEmpty == true
        guard onlineDevices.contains(where: { $0.id == id }), !featureLoading.contains(id), force || deviceFeatures[id] == nil || retryWithSession else { return }
        if hasSession { featureSessionDevices.insert(id) }
        featureLoading.insert(id)
        Task {
            defer {
                featureLoading.remove(id)
                // Device discovery can precede history. Retry once history arrives
                // so CLI model discovery has an existing session to initialize.
                if !hasSession, deviceFeatures[id]?.models.isEmpty == true, conversations.contains(where: { $0.deviceId == id && !$0.cached }) { loadDeviceOptions(id) }
            }
            do {
                let value = try await host.call("deviceOptions", ["id": id, "refresh": force])
                if let data = try? JSONSerialization.data(withJSONObject: value), let options = try? JSONDecoder().decode(DeviceFeatures.self, from: data) { deviceFeatures[id] = options }
            } catch { deviceFeatures[id] = DeviceFeatures(note: error.localizedDescription) }
        }
    }
    func performConversationAction(_ item: AgentConversation, _ action: String, value: String = "") {
        guard !conversationActions.contains(item.id) else { return }
        conversationActions.insert(item.id)
        Task {
            defer { conversationActions.remove(item.id) }
            do {
                if item.provider == "assistant" {
                    let result = try directAI.manage(item.id, action: action, value: value)
                    if let result { select(result) } else if action == "delete" || action == "archive", selectedID == item.id { select(nil) }
                } else {
                    let result = try await host.call("sessionAction", ["key": item.id, "action": action, "value": value]) as? [String: Any]
                    if action == "fork", let id = result?["id"] as? String { scope = "all"; select(id) }
                    else if (action == "archive" || action == "delete"), selectedID == item.id { select(nil) }
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    func groupName(_ device: RemoteDevice) -> String {
        if device.remoteId == "localhost" { return "本机" }
        return hostGroups[device.id]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? device.name.replacingOccurrences(of: ".local", with: "")
    }
    func deviceGroupID(_ device: RemoteDevice) -> String {
        device.remoteId == "localhost" ? "local" : "remote:" + groupName(device).lowercased()
    }
    var deviceGroups: [DeviceGroup] {
        let grouped = Dictionary(grouping: connectedDevices, by: deviceGroupID)
        return grouped.map { key, devices in DeviceGroup(id: key, name: key == "local" ? "本机" : groupName(devices[0]), local: key == "local", devices: devices.sorted { $0.provider < $1.provider }) }.sorted { $0.local != $1.local ? $0.local : $0.name < $1.name }
    }
    func saveHostGroup(_ id: String, name: String) { hostGroups[id] = name; UserDefaults.standard.set(hostGroups, forKey: "devices.groups") }
}
private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

struct ConversationMenu: View {
    @Environment(AppModel.self) var model
    let item: AgentConversation
    private var actions: [String] { item.provider == "assistant" ? ["rename", "archive", "delete", "fork"] : model.deviceFeatures[item.deviceId]?.actions ?? [] }
    var body: some View {
        Button { model.togglePinned(item) } label: { Label(model.pinnedIDs.contains(item.id) ? "取消置顶" : "置顶对话", systemImage: model.pinnedIDs.contains(item.id) ? "pin.slash" : "pin") }
        Divider()
        ConversationGroupMembership(item: item)
        Button(model.unreadIDs.contains(item.id) ? "标记为已读" : "标记为未读") { model.markRead(item, read: model.unreadIDs.contains(item.id)) }
        Button("复制 Session ID") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.remoteId, forType: .string) }
        if !item.cwd.isEmpty { Button("复制项目路径") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.cwd, forType: .string) } }
        Divider()
        Button { model.beginHandoff(.main, item) } label: { Label("换一个 Agent 继续…", systemImage: "arrow.left.arrow.right") }
            .disabled(model.handoffBlocked(item) != nil).help(model.handoffBlocked(item) ?? "")
        Divider()
        if actions.contains("rename") { Button("重命名…") { model.renameValue = item.title; model.pendingConversationAction = .init(item: item, action: "rename") } }
        if actions.contains("fork") { Button("复制会话（Fork）") { model.performConversationAction(item, "fork") }.disabled(item.isRunning) }
        if actions.contains("archive") { Button("归档") { model.performConversationAction(item, "archive") }.disabled(item.isRunning) }
        if actions.contains("delete") { Button(item.provider == "claude" ? "删除（移到废纸篓）…" : "删除…", role: .destructive) { model.pendingConversationAction = .init(item: item, action: "delete") }.disabled(item.isRunning) }
        if actions.isEmpty { Text(model.featureLoading.contains(item.deviceId) ? "正在读取 Agent 能力…" : "会话管理能力尚未加载") }
    }
}
struct SidebarDeviceGroups: View {
    @Environment(AppModel.self) var model
    var body: some View {
        ForEach([true, false], id: \.self) { local in
            let groups = model.deviceGroups.filter { $0.local == local }
            if !groups.isEmpty {
                if !local { Text("远程设备").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.leading, 10).padding(.top, 12).padding(.bottom, 3) }
                ForEach(groups) { group in
                    Button { model.browse("host:" + group.id) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: local ? "laptopcomputer" : "desktopcomputer").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 20)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.name).font(.system(size: 12)).lineLimit(1)
                                HStack(spacing: 5) { ForEach(Array(group.devices.prefix(3))) { device in AgentMark(provider: device.provider, size: 13).opacity(device.online ? 1 : 0.35) }; Text("\(group.devices.count) 个 Agent").font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize() }
                            }
                            Spacer(minLength: 0)
                            Circle().fill(group.online ? Color.green.opacity(0.7) : Color.secondary.opacity(0.3)).frame(width: 5, height: 5)
                        }.padding(.horizontal, 10).padding(.vertical, 9)
                    }.buttonStyle(QuietButtonStyle(selected: !model.showingStatistics && model.scope == "host:" + group.id)).help(group.devices.map { model.agentName($0.provider) + " · " + $0.name }.joined(separator: "\n"))
                }
            }
        }
    }
}
