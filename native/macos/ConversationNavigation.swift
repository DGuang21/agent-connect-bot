import SwiftUI

struct ConversationScopeTitle: View {
    @Environment(AppModel.self) var model
    var body: some View {
        HStack(spacing: 5) {
            if model.currentCustomGroup != nil { Image(systemName: "folder") }
            Text(model.scopeTitle).lineLimit(1)
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .help(model.scopeTitle).accessibilityIdentifier("conversation-scope-title")
    }
}

struct ConversationScopeChoices: View {
    @Environment(AppModel.self) var model

    private func choice(_ title: String, _ scope: String) -> some View {
        MenuCheck(title, on: (model.scope ?? "all") == scope) { model.browse(scope) }
    }

    var body: some View {
        choice("全部对话", "all")
        choice("进行中", "running")
        let types = model.brandIDs
        let additional = Set(model.conversations.map { AppModel.brand($0.provider) }).subtracting(types)
        Menu("Agent 类型") {
            ForEach(types + additional.sorted(), id: \.self) { provider in
                choice(model.agentName(provider), "provider:" + provider)
            }
        }
        let hosts = model.deviceGroups
        Menu("设备") {
            ForEach([true, false], id: \.self) { local in
                let groups = hosts.filter { $0.local == local }
                if !groups.isEmpty {
                    Section(local ? "本机" : "远程设备") {
                        ForEach(groups) { group in choice(group.name, "host:" + group.id) }
                    }
                }
            }
        }.disabled(hosts.isEmpty)
        let workspaces = model.workspaceChoices
        Menu("工作区") {
            ForEach(workspaces) { workspace in
                choice(workspace.detail.isEmpty ? workspace.title : workspace.detail, workspace.id)
            }
        }.disabled(workspaces.isEmpty)
    }
}

struct SidebarSearchButton: View {
    @Environment(AppModel.self) var model
    var compact = false
    @State private var presented = false
    @FocusState private var focused: Bool
    private func open() {
        model.browse(model.scope ?? "all")
        presented = true
        model.focusSearch = false
    }
    var body: some View {
        @Bindable var model = model
        Button(action: open) {
            if compact {
                RailGlyph(symbol: "magnifyingglass", selected: !model.search.isEmpty, badge: model.search.isEmpty ? nil : Color.agentAccent)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14)).frame(width: 18)
                    Text(model.search.isEmpty ? "搜索" : model.search).font(.system(size: 13.5)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("⌘F").font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.3))
                }.foregroundStyle(model.search.isEmpty ? Color.primary.opacity(0.85) : Color.agentAccent)
                    .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
            }
        }.buttonStyle(QuietButtonStyle(selected: !compact && !model.search.isEmpty))
            .help(model.search.isEmpty ? "搜索对话 ⌘F" : "搜索：" + model.search).accessibilityLabel("搜索对话 ⌘F")
            .popover(isPresented: $presented, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("搜索对话").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(model.scopeTitle).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("标题、工作区、设备…", text: $model.search).textFieldStyle(.plain).focused($focused)
                            .accessibilityLabel("搜索对话关键词").onSubmit { presented = false }
                        if !model.search.isEmpty {
                            Button { model.search = ""; focused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).accessibilityLabel("清除搜索")
                        }
                    }.padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    Text("\(model.filtered.count) 个匹配 · 按回车查看列表").font(.system(size: 10)).foregroundStyle(.secondary)
                }.padding(16).frame(width: 290).onAppear { focused = true }
                    .onExitCommand { presented = false }
            }
            .onAppear { if model.focusSearch { open() } }
            .onChange(of: model.focusSearch) { _, requested in if requested { open() } }
    }
}
