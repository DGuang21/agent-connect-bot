import SwiftUI
import AppKit

// Native, selectable code with bounded layout. Updates in place while streaming.
struct ChatCodeView: NSViewRepresentable {
    let text: String
    var language = ""
    var wrap = false
    var label = "代码内容"
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true
        let view = NSTextView(); view.isEditable = false; view.isSelectable = true; view.drawsBackground = false; view.isRichText = false
        view.textContainerInset = NSSize(width: 13, height: 2); view.isVerticallyResizable = true; view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = view; updateNSView(scroll, context: context); return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.setAccessibilityLabel(label)
        let layoutChanged = context.coordinator.wrap != wrap
        if layoutChanged {
            context.coordinator.wrap = wrap; view.isHorizontallyResizable = !wrap; view.autoresizingMask = wrap ? [.width] : []
            view.textContainer?.widthTracksTextView = wrap
            view.textContainer?.containerSize = NSSize(width: wrap ? max(1, scroll.contentSize.width - 26) : CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            scroll.hasHorizontalScroller = !wrap
            if wrap { view.setFrameSize(NSSize(width: max(1, scroll.contentSize.width), height: view.frame.height)) }
        }
        guard context.coordinator.text != text || context.coordinator.language != language || layoutChanged else { return }
        let selected = view.selectedRange(), origin = scroll.contentView.bounds.origin
        context.coordinator.text = text; context.coordinator.language = language
        view.textStorage?.setAttributedString(ChatCodeHighlight.render(text, language: language))
        view.sizeToFit()
        if selected.location + selected.length <= (text as NSString).length { view.setSelectedRange(selected) }
        scroll.contentView.scroll(to: origin); scroll.reflectScrolledClipView(scroll.contentView)
    }
    final class Coordinator { var text: String?; var language: String?; var wrap: Bool? }
}
enum ChatCodeHighlight {
    private static let cache: NSCache<NSString, NSAttributedString> = { let value = NSCache<NSString, NSAttributedString>(); value.countLimit = 80; value.totalCostLimit = 2 * 1024 * 1024; return value }()
    static func render(_ text: String, language: String) -> NSAttributedString {
        let key = (language + "\n" + text) as NSString
        if let found = cache.object(forKey: key) { return found }
        let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = 20; paragraph.maximumLineHeight = 20
        // AppKit's 12 default tab stops run out near 336pt and force a wrap; tabs here are 4 columns forever.
        paragraph.tabStops = []; paragraph.defaultTabInterval = 4 * ("0" as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)]).width
        let value = NSMutableAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
        if !["text", "txt", "log"].contains(language) {
            let rules: [(String, NSColor)] = [
                (#"\b(?:let|var|const|func|function|return|import|from|class|struct|if|else|async|await|export|def|for|in|try|catch|throw|throws|public|private|true|false|null|nil|None|True|False)\b"#, .systemPurple),
                (#"\b\d+(?:\.\d+)?\b"#, .systemOrange),
                (#"\"(?:[^\"\\]|\\.)*\"|'(?:[^'\\]|\\.)*'"#, .systemGreen),
                (#"(?m)^\s*//[^\n]*|^\s*#[^\n]*|<!--(?s:.*?)-->"#, .secondaryLabelColor)
            ]
            for (pattern, color) in rules { if let regex = try? NSRegularExpression(pattern: pattern) { for match in regex.matches(in: text, range: NSRange(location: 0, length: value.length)) { value.addAttribute(.foregroundColor, value: color, range: match.range) } } }
        }
        if text.utf8.count < 50000 { cache.setObject(value, forKey: key, cost: text.utf8.count * 8) }
        return value
    }
}

/// One tool step as a Kimi Code activity line: a 20 pt icon column, "运行 <command>"
/// in secondary text and a chevron. Details open underneath, indented past the icon.
struct ChatToolRecord: View {
    let item: ChatMessage
    var reveal = false
    @State private var expanded = false
    @State private var tab = "output"
    @State private var copied = false
    @State private var hovering = false
    private var prose: Bool { ["reasoning", "plan"].contains(item.type) }
    private var output: String { prose ? item.text : item.output }
    private var content: String { tab == "input" ? formattedInput : output }
    private var formattedInput: String {
        guard let data = item.input.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data), let pretty = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]), let text = String(data: pretty, encoding: .utf8) else { return item.input }
        return text
    }
    private var additions: Int { item.fileDiffs.reduce(0) { $0 + $1.additions } }
    private var deletions: Int { item.fileDiffs.reduce(0) { $0 + $1.deletions } }
    private var title: String { item.type == "reasoning" && item.running ? "正在思考" : item.activityTitle }
    /// "· 18s" from the host's measured duration, else its start/end stamps.
    /// Sub-second steps carry no number, so the timeline only calls out the ones that took time.
    private var durationText: String? {
        let seconds: Double
        if let start = item.startedAt, let end = item.endedAt, end > start { seconds = end.timeIntervalSince(start) }
        else if let ms = item.durationMs, ms > 0 { seconds = ms / 1000 }
        else { return nil }
        return seconds >= 1 ? ChatFormatting.duration(seconds) : nil
    }
    private var detail: String { item.type == "reasoning" || item.activitySummary == title ? "" : item.activitySummary }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }; if output.isEmpty { tab = "input" } } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.activityIcon).font(.system(size: 13)).foregroundStyle(DS.textFaint).frame(width: 20, height: 20)
                    HStack(spacing: 6) {
                        Text(title).layoutPriority(1)
                        if !detail.isEmpty { Text(detail).truncationMode(.tail) }
                    }.lineLimit(1).foregroundStyle(hovering || expanded ? Color.primary.opacity(0.8) : DS.textMuted)
                    if let durationText, !item.running { Text("· " + durationText).foregroundStyle(DS.textFaint).fixedSize() }
                    if additions + deletions > 0 { DiffStat(added: additions, removed: deletions) }
                    if item.running && item.type != "reasoning" { ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 12, height: 12) }
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(DS.textFaint).rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                }.font(.system(size: 13)).padding(.vertical, 2).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel((expanded ? "收起 " : "展开 ") + title + (detail.isEmpty ? "" : " " + detail))
                .help(detail.isEmpty ? title : title + " " + detail)
            if expanded {
                Group {
                    if prose {
                        MarkdownContent(text: String(output.prefix(24000))).foregroundStyle(DS.textMuted).padding(.vertical, 2)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 2) {
                                if !item.input.isEmpty { tabButton("输入", "input") }
                                if !output.isEmpty { tabButton("结果", "output") }
                                Spacer()
                                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(content, forType: .string); copied = true } label: {
                                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11)).foregroundStyle(DS.textMuted).frame(width: 24, height: 24)
                                }.buttonStyle(QuietButtonStyle()).help(copied ? "已复制" : "复制").accessibilityLabel("复制")
                            }.padding(.leading, 8).padding(.trailing, 6).frame(height: 34)
                            if content.isEmpty { Text(item.running ? "等待工具返回…" : "没有文本输出").font(.system(size: 12)).foregroundStyle(DS.textFaint).padding(.horizontal, 14).padding(.bottom, 12) }
                            else { ChatCodeView(text: String(content.prefix(48000)), language: tab == "input" ? "json" : "log", label: tab == "input" ? "工具输入" : "工具结果").frame(height: min(280, max(30, CGFloat(content.prefix(48000).filter { $0 == "\n" }.count + 1) * 20 + 10))).padding(.bottom, 8) }
                            if content.count > 48000 { Text("显示前 48,000 字符 · 复制可获取完整内容").font(.system(size: 11)).foregroundStyle(DS.textFaint).padding(.horizontal, 14).padding(.bottom, 10) }
                        }.background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.strongLine, lineWidth: 0.5))
                            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
                    }
                }.padding(.leading, 28).transition(.opacity)
            }
        }.onAppear { if reveal { expanded = true } }.onChange(of: reveal) { _, value in if value { expanded = true } }
    }
    private func tabButton(_ title: String, _ id: String) -> some View {
        Button { tab = id; copied = false } label: {
            Text(title).font(.system(size: 12, weight: tab == id ? .medium : .regular)).foregroundStyle(tab == id ? Color.primary.opacity(0.85) : DS.textMuted)
                .padding(.horizontal, 9).frame(height: 24).background(tab == id ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
    }
}
