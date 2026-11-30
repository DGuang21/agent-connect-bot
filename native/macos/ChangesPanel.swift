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
        let list = files
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("范围", selection: $scope) { ForEach(Scope.allCases.filter { $0 != .workspace || model.capabilities.workspaceDiff == true }) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 200)
                Spacer()
                let totals = list.reduce((0, 0)) { ($0.0 + $1.additions, $0.1 + $1.deletions) }
                if !list.isEmpty {
                    Text("\(list.count) 个文件").foregroundStyle(.secondary)
                    Text("+\(totals.0)").foregroundStyle(DiffColors.added)
                    Text("−\(totals.1)").foregroundStyle(DiffColors.removed)
                }
                if scope == .workspace { Button { load(refresh: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).disabled(loading).help("重新读取工作区改动") }
            }.font(.system(size: 11, weight: .medium)).monospacedDigit().padding(.horizontal, 14).frame(height: 44)
            Divider().opacity(0.6)
            if scope == .workspace && loading { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if scope == .workspace, let failure { emptyState("无法读取工作区改动", failure, "exclamationmark.triangle") }
            else if list.isEmpty { emptyState(scope == .workspace ? "工作区没有未推送的改动" : "还没有文件改动", scope == .workspace ? "与远端分支相比没有差异。" : "Agent 修改文件后会显示在这里。", "doc.text.magnifyingglass") }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(list) { file in
                            DiffFileCard(file: file, expanded: Binding(get: { selection == file.id || (selection == nil && list.count == 1) }, set: { selection = $0 ? file.id : nil }))
                        }
                    }.padding(12)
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

enum DiffColors {
    static let added = Color.adaptive(0x1A7F37, 0x56D364)
    static let removed = Color.adaptive(0xCF222E, 0xF85149)
    static let addedLine = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.18, green: 0.63, blue: 0.26, alpha: 0.16) : NSColor(srgbRed: 0.85, green: 0.97, blue: 0.87, alpha: 1) }
    static let removedLine = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.97, green: 0.32, blue: 0.29, alpha: 0.16) : NSColor(srgbRed: 1.0, green: 0.92, blue: 0.91, alpha: 1) }
    static let hunk = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.35, green: 0.55, blue: 0.95, alpha: 0.14) : NSColor(srgbRed: 0.92, green: 0.95, blue: 1.0, alpha: 1) }
}

/// One changed file: a header row that expands into its patch, like Codex's review list.
struct DiffFileCard: View {
    let file: DiffFile
    @Binding var expanded: Bool
    @State private var hovering = false
    @State private var copied = false
    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 10)
                    Text(badge).font(.system(size: 9.5, weight: .bold, design: .monospaced)).foregroundStyle(color).frame(width: 15, height: 15).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                    Text((file.path as NSString).lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text((file.path as NSString).deletingLastPathComponent).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 6)
                    if hovering || copied {
                        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(file.patch, forType: .string); copied = true } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11)) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("复制此文件的 diff")
                    }
                    HStack(spacing: 5) {
                        if file.additions > 0 { Text("+\(file.additions)").foregroundStyle(DiffColors.added) }
                        if file.deletions > 0 { Text("−\(file.deletions)").foregroundStyle(DiffColors.removed) }
                    }.font(.system(size: 11, weight: .medium, design: .monospaced))
                }.padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.help(file.oldPath.map { $0 + " → " + file.path } ?? file.path)
            if expanded {
                Divider().opacity(0.5)
                PatchTextView(patch: file.patch).frame(height: min(520, max(60, CGFloat(PatchTextView.visibleLineCount(file.patch)) * 18 + 16)))
            }
        }.background(DS.panel, in: RoundedRectangle(cornerRadius: 9)).clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DS.hairline))
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
    private var badge: String { switch file.kind { case .add: "A"; case .delete: "D"; case .rename: "R"; case .update: "M" } }
    private var color: Color { switch file.kind { case .add: DiffColors.added; case .delete: DiffColors.removed; case .rename: .blue; case .update: .orange } }
}

/// Read-only colored patch. Rendered as one attributed string in a native text
/// view, so long diffs scroll smoothly and remain selectable. Git headers are
/// hidden; hunks show old/new line numbers in a gutter.
struct PatchTextView: NSViewRepresentable {
    let patch: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView { text.isEditable = false; text.isSelectable = true; text.drawsBackground = false; text.textContainerInset = NSSize(width: 0, height: 6); text.isHorizontallyResizable = true; text.textContainer?.widthTracksTextView = false; text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude); text.textContainer?.lineFragmentPadding = 0 }
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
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
    private static func isHeader(_ line: Substring) -> Bool {
        line.hasPrefix("diff --git") || line.hasPrefix("index ") || line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("new file mode") || line.hasPrefix("deleted file mode") || line.hasPrefix("similarity index") || line.hasPrefix("rename from") || line.hasPrefix("rename to") || line.hasPrefix("old mode") || line.hasPrefix("new mode")
    }
    static func visibleLineCount(_ patch: String) -> Int { min(6000, patch.split(separator: "\n", omittingEmptySubsequences: false).filter { !isHeader($0) }.count) }
    private static let hunkPattern = try! NSRegularExpression(pattern: #"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)$"#)
    // Caps very large patches to keep layout responsive; copy still has the full text.
    static func render(_ patch: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), gutterFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 2; paragraph.minimumLineHeight = 16
        let result = NSMutableAttributedString()
        let lines = patch.split(separator: "\n", omittingEmptySubsequences: false).filter { !isHeader($0) }
        var old = 0, new = 0
        func gutter(_ a: Int?, _ b: Int?) -> String { (a.map { String($0) } ?? "").leftPad(4) + " " + (b.map { String($0) } ?? "").leftPad(4) + "  " }
        for (index, line) in lines.prefix(6000).enumerated() {
            let text = String(line), end = index < min(lines.count, 6000) - 1 ? "\n" : ""
            var background: NSColor?, color = NSColor.labelColor, prefix = gutter(nil, nil)
            if line.hasPrefix("@@") {
                let range = NSRange(text.startIndex..., in: text)
                if let match = hunkPattern.firstMatch(in: text, range: range), let a = Range(match.range(at: 1), in: text), let b = Range(match.range(at: 2), in: text) { old = Int(text[a]) ?? 0; new = Int(text[b]) ?? 0 }
                background = DiffColors.hunk; color = .secondaryLabelColor
            } else if line.hasPrefix("+") { prefix = gutter(nil, new); new += 1; background = DiffColors.addedLine }
            else if line.hasPrefix("-") { prefix = gutter(old, nil); old += 1; background = DiffColors.removedLine }
            else if line.hasPrefix("\\") { color = .tertiaryLabelColor }
            else { prefix = gutter(old, new); old += 1; new += 1 }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if let background { attributes[.backgroundColor] = background }
            var gutterAttributes = attributes; gutterAttributes[.font] = gutterFont; gutterAttributes[.foregroundColor] = NSColor.tertiaryLabelColor
            result.append(NSAttributedString(string: " " + prefix, attributes: gutterAttributes))
            result.append(NSAttributedString(string: text + "    " + end, attributes: attributes))
        }
        if lines.count > 6000 { result.append(NSAttributedString(string: "\n… 还有 \(lines.count - 6000) 行，请复制完整 diff 查看", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])) }
        return result
    }
}

private extension String {
    func leftPad(_ width: Int) -> String { count >= width ? self : String(repeating: " ", count: width - count) + self }
}
