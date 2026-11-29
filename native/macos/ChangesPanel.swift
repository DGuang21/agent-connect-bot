import SwiftUI
import AppKit

/// Side panel listing file changes for the selected conversation.
/// "本轮" and "全部" use data already streamed; "工作区" asks the host once on demand.
struct ChangesPanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var chat: ConversationState
    enum Scope: String, CaseIterable, Identifiable { case turn = "本轮", session = "全部", workspace = "工作区"; var id: Self { self } }
    @State private var scope: Scope = .turn
    @State private var selection: String?
    @State private var workspace: (sha: String, files: [DiffFile])?
    @State private var loading = false
    @State private var failure: String?
    private var lastTurn: String? { model.messages.last(where: { !$0.turnID.isEmpty })?.turnID }
    private var files: [DiffFile] {
        switch scope {
        case .turn:
            guard let turn = lastTurn else { return [] }
            if let diff = model.turnDiffs[turn], !diff.isEmpty { return DiffFile.parse(diff) }
            return merge(model.messages.filter { $0.turnID == turn }.flatMap(\.fileDiffs))
        case .session:
            let order = Array(NSOrderedSet(array: model.messages.map(\.turnID))) as? [String] ?? []
            let perTurn = order.flatMap { turn -> [DiffFile] in
                if let diff = model.turnDiffs[turn], !diff.isEmpty { return DiffFile.parse(diff) }
                return model.messages.filter { $0.turnID == turn }.flatMap(\.fileDiffs)
            }
            return merge(perTurn)
        case .workspace: return workspace?.files ?? []
        }
    }
    // Later edits of the same path replace earlier ones; counts accumulate.
    private func merge(_ list: [DiffFile]) -> [DiffFile] {
        var order: [String] = [], map: [String: DiffFile] = [:]
        for file in list {
            if var existing = map[file.path] { existing.additions += file.additions; existing.deletions += file.deletions; existing.patch += "\n" + file.patch; if file.kind != .update { existing.kind = file.kind }; map[file.path] = existing }
            else { order.append(file.path); map[file.path] = file }
        }
        return order.compactMap { map[$0] }
    }
    var body: some View {
        let list = files, selected = list.first { $0.id == selection } ?? list.first
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("范围", selection: $scope) { ForEach(Scope.allCases.filter { $0 != .workspace || model.capabilities.workspaceDiff == true }) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 220)
                Spacer()
                let totals = list.reduce((0, 0)) { ($0.0 + $1.additions, $0.1 + $1.deletions) }
                if !list.isEmpty { Text("\(list.count) 个文件").foregroundStyle(.secondary); Text("+\(totals.0)").foregroundStyle(.green); Text("−\(totals.1)").foregroundStyle(.red) }
                if scope == .workspace { Button { load(refresh: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).disabled(loading).help("重新读取工作区改动") }
            }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 14).frame(height: 44)
            Divider()
            if scope == .workspace && loading { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if scope == .workspace, let failure { emptyState("无法读取工作区改动", failure, "exclamationmark.triangle") }
            else if list.isEmpty { emptyState(scope == .workspace ? "工作区没有未推送的改动" : "还没有文件改动", scope == .workspace ? "与远端分支相比没有差异。" : "Agent 修改文件后会显示在这里。", "doc.text.magnifyingglass") }
            else {
                HSplitView {
                    List(list, selection: Binding(get: { selected?.id }, set: { selection = $0 })) { file in DiffFileRow(file: file).tag(file.id) }
                        .listStyle(.sidebar).frame(minWidth: 150, idealWidth: 180, maxWidth: 260)
                    if let selected { DiffPatchView(file: selected).frame(minWidth: 260) }
                }
            }
            if scope == .workspace, let sha = workspace?.sha, !sha.isEmpty {
                Divider(); Text("对比基准 \(String(sha.prefix(10)))").font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
            }
        }
        .onChange(of: scope) { _, value in selection = nil; if value == .workspace, workspace == nil { load(refresh: false) } }
        .onChange(of: model.selectedID) { _, _ in workspace = nil; failure = nil; selection = nil; if scope == .workspace { load(refresh: false) } }
    }
    private func emptyState(_ title: String, _ detail: String, _ symbol: String) -> some View {
        VStack(spacing: 8) { Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary); Text(title).font(.headline); Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func load(refresh: Bool) {
        guard let key = model.selectedID, !loading else { return }
        loading = true; failure = nil
        Task {
            defer { loading = false }
            do {
                let value = try await model.host.call("workspaceDiff", ["key": key, "refresh": refresh]) as? [String: Any] ?? [:]
                guard model.selectedID == key else { return }
                workspace = (value["sha"] as? String ?? "", DiffFile.parse(value["diff"] as? String ?? ""))
            } catch { if model.selectedID == key { failure = error.localizedDescription } }
        }
    }
}

struct DiffFileRow: View {
    let file: DiffFile
    var body: some View {
        HStack(spacing: 8) {
            Text(badge).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(color).frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text((file.path as NSString).lastPathComponent).font(.system(size: 12)).lineLimit(1)
                Text((file.path as NSString).deletingLastPathComponent).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 4)
            if file.additions > 0 { Text("+\(file.additions)").foregroundStyle(.green) }
            if file.deletions > 0 { Text("−\(file.deletions)").foregroundStyle(.red) }
        }.font(.system(size: 10, weight: .medium, design: .monospaced)).help(file.oldPath.map { $0 + " → " + file.path } ?? file.path)
    }
    private var badge: String { switch file.kind { case .add: "A"; case .delete: "D"; case .rename: "R"; case .update: "M" } }
    private var color: Color { switch file.kind { case .add: .green; case .delete: .red; case .rename: .blue; case .update: .orange } }
}

/// Read-only colored patch. Rendered as one attributed string in a native text
/// view, so long diffs scroll smoothly and remain selectable.
struct DiffPatchView: View {
    let file: DiffFile
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(file.path).font(.system(size: 11, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(file.patch, forType: .string) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("复制此文件的 diff")
            }.padding(.horizontal, 12).frame(height: 32).background(.quaternary.opacity(0.3))
            PatchTextView(patch: file.patch)
        }
    }
}

private struct PatchTextView: NSViewRepresentable {
    let patch: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView { text.isEditable = false; text.isSelectable = true; text.drawsBackground = false; text.textContainerInset = NSSize(width: 10, height: 8); text.isHorizontallyResizable = true; text.textContainer?.widthTracksTextView = false; text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude) }
        scroll.hasHorizontalScroller = true; scroll.drawsBackground = false
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, context.coordinator.rendered != patch else { return }
        context.coordinator.rendered = patch
        text.textStorage?.setAttributedString(Self.render(patch))
        text.scroll(.zero)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var rendered: String? }
    // Caps very large patches to keep layout responsive; copy still has the full text.
    static func render(_ patch: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), result = NSMutableAttributedString()
        let lines = patch.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.prefix(6000).enumerated() {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            if line.hasPrefix("+") && !line.hasPrefix("+++") { attributes[.foregroundColor] = NSColor.systemGreen; attributes[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(0.09) }
            else if line.hasPrefix("-") && !line.hasPrefix("---") { attributes[.foregroundColor] = NSColor.systemRed; attributes[.backgroundColor] = NSColor.systemRed.withAlphaComponent(0.09) }
            else if line.hasPrefix("@@") { attributes[.foregroundColor] = NSColor.systemBlue }
            else if line.hasPrefix("diff ") || line.hasPrefix("index ") || line.hasPrefix("+++") || line.hasPrefix("---") { attributes[.foregroundColor] = NSColor.secondaryLabelColor }
            result.append(NSAttributedString(string: String(line) + (index < lines.count - 1 ? "\n" : ""), attributes: attributes))
        }
        if lines.count > 6000 { result.append(NSAttributedString(string: "\n… 还有 \(lines.count - 6000) 行，请复制完整 diff 查看", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])) }
        return result
    }
}
