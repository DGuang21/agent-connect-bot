import SwiftUI
import AppKit

/// Side panel listing file changes for the selected conversation.
/// "本轮" and "全部" use data already streamed; "工作区" asks the host once on demand.
/// A summary card sits above the file cards; cards can be expanded one by one or all at once.
struct ChangesPanel: View {
    @Environment(AppModel.self) var model
    @Environment(ConversationState.self) private var chat
    enum Scope: String, CaseIterable, Identifiable { case turn = "本轮", session = "全部", workspace = "工作区"; var id: Self { self } }
    @State private var scope: Scope = .turn
    @State private var expanded: Set<String> = []
    /// Until the user toggles a card, a lone file opens by itself.
    @State private var touched = false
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
    private var scopes: [Scope] { Scope.allCases.filter { $0 != .workspace || model.capabilities.workspaceDiff == true } }
    private func isOpen(_ file: DiffFile, in list: [DiffFile]) -> Bool { touched ? expanded.contains(file.id) : (list.count == 1 || expanded.contains(file.id)) }
    private func setOpen(_ file: DiffFile, _ open: Bool, in list: [DiffFile]) {
        if !touched { expanded = list.count == 1 ? [file.id] : expanded; touched = true }
        if open { expanded.insert(file.id) } else { expanded.remove(file.id) }
    }
    private func reset() { expanded = []; touched = false }
    var body: some View {
        let list = files
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                PillSegments(items: scopes, selection: $scope, title: \.rawValue, height: 24)
                Spacer(minLength: 0)
                if scope == .workspace {
                    HeaderIconButton(symbol: "arrow.clockwise", title: "重新读取工作区改动") { load(refresh: true) }.disabled(loading)
                }
            }.padding(.horizontal, 12).frame(height: 44)
            if scope == .workspace && loading {
                VStack(spacing: 10) { ProgressView().controlSize(.small); Text("正在读取工作区改动…").font(.system(size: 12)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            else if scope == .workspace, let failure { PanelEmptyState(symbol: "exclamationmark.triangle", title: "无法读取工作区改动", detail: failure, tint: .orange) }
            else if list.isEmpty {
                PanelEmptyState(symbol: scope == .workspace ? "checkmark.seal" : "plusminus", title: scope == .workspace ? "工作区很干净" : scope == .turn ? "这一轮没有改动文件" : "还没有文件改动",
                                detail: scope == .workspace ? "工作区和对比基准一致，没有未提交或未推送的改动。" : "Agent 修改文件后，改动会按文件列在这里，可以展开查看完整 diff。", tint: scope == .workspace ? DiffColors.added : .secondary)
            }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        summary(list)
                        HStack {
                            Text("文件").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
                            Spacer()
                            if list.count > 1 && list.count <= 40 {
                                let all = list.allSatisfy { isOpen($0, in: list) }
                                Button(all ? "全部收起" : "全部展开") { withAnimation(.easeOut(duration: 0.16)) { touched = true; expanded = all ? [] : Set(list.map(\.id)) } }
                                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.agentAccent)
                            }
                        }.padding(.horizontal, 4).padding(.top, 6)
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(list) { file in
                                DiffFileCard(file: file, expanded: Binding(get: { isOpen(file, in: list) }, set: { setOpen(file, $0, in: list) }))
                            }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 14).padding(.top, 2)
                }
            }
        }
        .onChange(of: scope) { _, value in reset(); if value == .workspace, workspace == nil { load(refresh: false) } }
        .onChange(of: model.selectedID) { _, _ in workspace = nil; failure = nil; reset(); if scope == .workspace { load(refresh: false) } }
    }
    private func summary(_ list: [DiffFile]) -> some View {
        let added = list.reduce(0) { $0 + $1.additions }, removed = list.reduce(0) { $0 + $1.deletions }
        let kinds = Dictionary(grouping: list, by: \.kind).mapValues(\.count)
        let caption: String = {
            switch scope {
            case .turn: return "最近一轮"
            case .session: return "整个对话"
            case .workspace: return workspace.map { $0.sha.isEmpty ? "相对当前提交" : "对比基准 " + String($0.sha.prefix(10)) } ?? "相对当前提交"
            }
        }()
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: "doc.badge.ellipsis").font(.system(size: 15)).foregroundStyle(Color.agentAccent)
                .frame(width: 34, height: 34).background(Color.agentAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(list.count) 个文件已修改").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 6) {
                    Text(caption).font(.system(size: 11, design: scope == .workspace ? .monospaced : .default)).foregroundStyle(.secondary)
                    ForEach([DiffFile.Kind.add, .delete, .rename], id: \.self) { kind in
                        if let count = kinds[kind] { Text("\(DiffFileCard.label(kind)) \(count)").font(.system(size: 10, weight: .medium)).foregroundStyle(DiffFileCard.color(kind)) }
                    }
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 6) {
                    Text("+\(added)").foregroundStyle(DiffColors.added)
                    Text("−\(removed)").foregroundStyle(DiffColors.removed)
                }.font(.system(size: 12, weight: .semibold, design: .monospaced))
                DiffBar(added: added, removed: removed)
            }
        }
        .padding(12).background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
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
/// Modified files show no kind label; added, deleted and renamed files get a coloured tag.
struct DiffFileCard: View {
    let file: DiffFile
    @Binding var expanded: Bool
    @State private var hovering = false
    @State private var copied = false
    static func label(_ kind: DiffFile.Kind) -> String { switch kind { case .add: "新增"; case .delete: "删除"; case .rename: "重命名"; case .update: "修改" } }
    static func color(_ kind: DiffFile.Kind) -> Color { switch kind { case .add: DiffColors.added; case .delete: DiffColors.removed; case .rename: .blue; case .update: .orange } }
    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 10)
                    Image(systemName: file.kind == .delete ? "doc.badge.minus" : file.kind == .add ? "doc.badge.plus" : "doc.text").font(.system(size: 12)).foregroundStyle(file.kind == .update ? Color.secondary : Self.color(file.kind)).frame(width: 15)
                    Text((file.path as NSString).lastPathComponent).font(.system(size: 12.5, weight: .medium)).strikethrough(file.kind == .delete, color: .secondary).lineLimit(1).layoutPriority(1)
                    if file.kind != .update {
                        Text(Self.label(file.kind)).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Self.color(file.kind))
                            .padding(.horizontal, 5).frame(height: 15).background(Self.color(file.kind).opacity(0.12), in: Capsule())
                    }
                    Text((file.path as NSString).deletingLastPathComponent).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 6)
                    if hovering || copied {
                        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(file.patch, forType: .string); copied = true } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11)).frame(width: 22, height: 22)
                        }.buttonStyle(QuietButtonStyle()).foregroundStyle(copied ? DiffColors.added : .secondary).help("复制此文件的 diff").transition(.opacity)
                    }
                    HStack(spacing: 5) {
                        if file.additions > 0 { Text("+\(file.additions)").foregroundStyle(DiffColors.added) }
                        if file.deletions > 0 { Text("−\(file.deletions)").foregroundStyle(DiffColors.removed) }
                    }.font(.system(size: 11, weight: .medium, design: .monospaced))
                }.padding(.horizontal, 10).frame(height: 36)
                    .background(hovering ? Color.primary.opacity(0.035) : .clear).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.help(file.oldPath.map { $0 != file.path ? $0 + " → " + file.path : file.path } ?? file.path)
            if expanded {
                Divider().opacity(0.5)
                PatchTextView(patch: file.patch).frame(height: min(520, max(60, CGFloat(PatchTextView.visibleLineCount(file.patch)) * 18 + 16)))
                    .background(DS.panel)
            }
        }.background(DS.codeSurface).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(hovering || expanded ? 0.12 : 0.08), lineWidth: 0.75))
            .animation(.easeOut(duration: 0.12), value: hovering)
            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }
}

/// Read-only colored patch. Rendered as one attributed string in a native text
/// view, so long diffs scroll smoothly and remain selectable. Git headers are
/// hidden; hunks show old/new line numbers in a gutter. Long lines scroll
/// sideways instead of wrapping, so every row keeps its line number.
struct PatchTextView: NSViewRepresentable {
    let patch: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView { text.isEditable = false; text.isSelectable = true; text.drawsBackground = false; text.textContainerInset = NSSize(width: 0, height: 6); text.isHorizontallyResizable = true; text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude); text.textContainer?.widthTracksTextView = false; text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude); text.textContainer?.lineFragmentPadding = 0 }
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, context.coordinator.rendered != patch else { return }
        context.coordinator.rendered = patch
        text.textStorage?.setAttributedString(Self.render(patch))
        text.sizeToFit()
        text.scroll(.zero)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var rendered: String? }
    private static func isHeader(_ line: Substring) -> Bool {
        line.hasPrefix("diff --git") || line.hasPrefix("index ") || line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("new file mode") || line.hasPrefix("deleted file mode") || line.hasPrefix("similarity index") || line.hasPrefix("rename from") || line.hasPrefix("rename to") || line.hasPrefix("old mode") || line.hasPrefix("new mode")
    }
    static func visibleLineCount(_ patch: String) -> Int {
        var lines = patch.split(separator: "\n", omittingEmptySubsequences: false).filter { !isHeader($0) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return min(6000, lines.count)
    }
    private static let hunkPattern = try! NSRegularExpression(pattern: #"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)$"#)
    // Caps very large patches to keep layout responsive; copy still has the full text.
    static func render(_ patch: String) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), gutterFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 2; paragraph.minimumLineHeight = 16
        // The default 12 tab stops end near 336pt and AppKit wraps any tab past them; use an endless 4-column interval.
        paragraph.tabStops = []; paragraph.defaultTabInterval = 4 * ("0" as NSString).size(withAttributes: [.font: font]).width
        let result = NSMutableAttributedString()
        var lines = patch.split(separator: "\n", omittingEmptySubsequences: false).filter { !isHeader($0) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        var old = 0, new = 0
        // Pad rows to a common width so added/removed backgrounds form even bands.
        let widest = lines.prefix(6000).reduce(0) { max($0, $1.count) }
        let band = min(widest, 240), padRows = lines.count * band <= 600_000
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
            let pad = padRows && background != nil ? max(4, band - text.count + 4) : 4
            result.append(NSAttributedString(string: text + String(repeating: " ", count: pad) + end, attributes: attributes))
        }
        if lines.count > 6000 { result.append(NSAttributedString(string: "\n… 还有 \(lines.count - 6000) 行，请复制完整 diff 查看", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])) }
        return result
    }
}

private extension String {
    func leftPad(_ width: Int) -> String { count >= width ? self : String(repeating: " ", count: width - count) + self }
}
