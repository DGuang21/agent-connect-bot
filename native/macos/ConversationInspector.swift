import SwiftUI

/// Right-hand inspector for the selected conversation: changes, terminal,
/// artifacts and dispatch, replacing separate popovers in the title bar.
struct ConversationInspector: View {
    enum Tab: String, CaseIterable, Identifiable { case changes, terminal, artifacts, dispatch; var id: Self { self } }
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var chat: ConversationState
    let selected: AgentConversation
    @Binding var tab: Tab
    let close: () -> Void
    private var local: Bool { model.devices.first(where: { $0.id == selected.deviceId })?.remoteId == "localhost" && selected.cwd.hasPrefix("/") }
    var tabs: [Tab] { Tab.allCases.filter { $0 != .terminal || local } }
    private func badge(_ tab: Tab) -> Int {
        switch tab {
        case .changes: chat.changedFileCount
        case .artifacts: model.artifactReferences.count
        case .dispatch: model.dispatchTasks.filter { $0.source == selected.id }.count
        case .terminal: model.shells.conversation(selected.id)?.running == true ? 1 : 0
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                InspectorTabs(tabs: tabs, selection: $tab, title: { ["changes": "改动", "terminal": "终端", "artifacts": "工件", "dispatch": "调度"][$0.rawValue]! },
                              symbol: { ["changes": "plusminus", "terminal": "terminal", "artifacts": "doc.richtext", "dispatch": "point.3.connected.trianglepath.dotted"][$0.rawValue]! }, badge: badge)
                Spacer(minLength: 0)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24) }.buttonStyle(QuietButtonStyle()).help("关闭检查器").accessibilityLabel("关闭检查器")
            }.padding(.horizontal, DS.Space.m).frame(height: 48).background(DS.panelHeader)
            Divider()
            Group {
                switch tab {
                case .changes: ChangesPanel()
                case .terminal: ConversationShellView(store: model.shells, key: selected.id, cwd: selected.cwd, title: selected.project)
                case .artifacts: artifacts
                case .dispatch: DispatchTasksView(source: selected.id, embedded: true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DS.panel)
        // The window uses a full-size content view; keep the tab bar at the top edge like the chat header.
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: tabs) { _, value in if !value.contains(tab) { tab = .changes } }
    }
    private var artifacts: some View {
        Group {
            if model.artifactReferences.isEmpty {
                VStack(spacing: 8) { Image(systemName: "doc.richtext").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary); Text("还没有工件").font(.headline); Text("Agent 回复里的文件链接、改动文件会出现在这里。").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView { LazyVStack(alignment: .leading, spacing: DS.Space.s) { ForEach(model.artifactReferences) { ArtifactCard(reference: $0) } }.padding(DS.Space.l) }
            }
        }
    }
}
