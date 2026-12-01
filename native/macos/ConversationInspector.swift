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
                              symbol: { ["changes": "plusminus.circle", "terminal": "apple.terminal", "artifacts": "doc.richtext", "dispatch": "point.3.connected.trianglepath.dotted"][$0.rawValue]! },
                              badge: { $0 == .terminal ? 0 : badge($0) }, live: { $0 == .terminal && badge($0) > 0 })
                Spacer(minLength: 0)
                HeaderIconButton(symbol: "sidebar.trailing", title: "关闭检查器", action: close)
            }.padding(.leading, 12).padding(.trailing, 10).frame(height: DS.headerHeight).windowDragArea()
            Divider().opacity(0.6)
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
        .onChange(of: tabs) { _, value in if !value.contains(tab) { tab = .changes } }
    }
    private var artifacts: some View {
        Group {
            if model.artifactReferences.isEmpty {
                PanelEmptyState(symbol: "doc.richtext", title: "还没有工件", detail: "Agent 回复里链接的文件和改动过的文件会收集在这里，点击即可预览。")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("\(model.artifactReferences.count) 个工件").font(.system(size: 12, weight: .semibold))
                            Text("· 点击在右侧预览").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 2)
                        LazyVStack(alignment: .leading, spacing: 6) { ForEach(model.artifactReferences) { ArtifactCard(reference: $0, wide: true) } }
                    }.padding(DS.Space.m)
                }
            }
        }
    }
}
