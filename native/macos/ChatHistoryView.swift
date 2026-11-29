import SwiftUI
import AppKit

extension AppModel {
    func reuseMessage(_ text: String, quote: Bool = false) {
        let value = quote ? text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n") + "\n\n" : text
        if let id = selectedID, directAI.chat(id) != nil {
            let old = directAI.drafts[id] ?? ""
            directAI.drafts[id] = old.isEmpty ? value : old + "\n\n" + value
        } else { draft = draft.isEmpty ? value : draft + "\n\n" + value }
        composerFocusToken += 1
    }
}

struct ChatHistoryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var chat: ConversationState
    let messages: [ChatMessage]
    let jump: (String) -> Void
    @State private var query = ""
    @State private var onlyMine = true
    @State private var selection = 0
    @FocusState private var focused: Bool
    private var rows: [ChatMessage] {
        messages.filter { (onlyMine ? $0.type == "user_message" : ["user_message", "assistant_message"].contains($0.type)) && (query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)) }.reversed()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("搜索这段对话…", text: $query).textFieldStyle(.plain).focused($focused).onSubmit { if rows.indices.contains(selection) { jump(rows[selection].id) } } }.padding(16)
            HStack { Picker("查找范围", selection: $onlyMine) { Text("我的提问").tag(true); Text("全部消息").tag(false) }.pickerStyle(.segmented).labelsHidden().frame(width: 200); Spacer(); Text("\(rows.count) 条").font(.caption).foregroundStyle(.secondary) }.padding(.horizontal, 14).padding(.bottom, 12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if rows.isEmpty { ContentUnavailableView(query.isEmpty ? "还没有消息" : "没有找到相关消息", systemImage: "text.magnifyingglass").padding(.vertical, 24) }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                            HStack(alignment: .top, spacing: 8) {
                                Button { jump(item.id) } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: item.type == "user_message" ? "text.bubble" : "sparkles").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 20).padding(.top, 3)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(item.type == "user_message" ? "我的提问" : "Agent 回复").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                            Text(excerpt(item.text)).font(.system(size: 12)).lineSpacing(3).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button { model.reuseMessage(item.text); jump(item.id) } label: { Image(systemName: "square.and.pencil").font(.system(size: 12)).padding(5) }.buttonStyle(.plain).foregroundStyle(.secondary).help("放入输入框继续编辑").accessibilityLabel("再次编辑提问")
                            }.padding(10).background(index == selection ? Color.agentAccent.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 9)).id(item.id)
                        }
                    }.padding(8)
                }.frame(height: 350).onChange(of: selection) { _, value in if rows.indices.contains(value) { proxy.scrollTo(rows[value].id, anchor: .center) } }
            }
            Divider()
            HStack { Text("搜索已加载的消息").font(.system(size: 10)).foregroundStyle(.tertiary); Spacer(); if model.hasMoreHistory { Button(model.olderBusy ? "加载中…" : "加载更早消息") { model.older() }.font(.system(size: 11)).buttonStyle(.plain).disabled(model.olderBusy) } }.padding(12)
        }.frame(width: 440).onAppear { focused = true }
            .onChange(of: query) { _, _ in selection = 0 }
            .onChange(of: onlyMine) { _, _ in selection = 0 }
            .onMoveCommand { direction in if direction == .up { selection = max(0, selection - 1) }; if direction == .down { selection = min(max(0, rows.count - 1), selection + 1) } }
    }
    private func excerpt(_ text: String) -> String {
        guard !query.isEmpty, let range = text.range(of: query, options: .caseInsensitive) else { return String(text.prefix(350)) }
        let start = text.index(range.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
        return (start > text.startIndex ? "…" : "") + String(text[start...].prefix(350))
    }
}
