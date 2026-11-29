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
        view.textContainerInset = NSSize(width: 13, height: 12); view.isVerticallyResizable = true; view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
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
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 4
        let value = NSMutableAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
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

struct ChatToolRecord: View {
    let item: ChatMessage
    @State private var expanded = false
    @State private var tab = "output"
    @State private var copied = false
    private var prose: Bool { ["reasoning", "plan"].contains(item.type) }
    private var output: String { prose ? item.text : item.output }
    private var content: String { tab == "input" ? formattedInput : output }
    private var formattedInput: String {
        guard let data = item.input.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data), let pretty = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]), let text = String(data: pretty, encoding: .utf8) else { return item.input }
        return text
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { expanded.toggle(); if output.isEmpty { tab = "input" } } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.activityIcon).frame(width: 14)
                    Text(item.activityTitle).fontWeight(.medium).lineLimit(1)
                    if !item.activitySummary.isEmpty { Text(item.activitySummary).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle).layoutPriority(-1) }
                    Spacer(minLength: 0)
                    if item.running { ProgressView().controlSize(.mini) }
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded ? 0 : -90))
                }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 8).padding(.horizontal, 10).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel((expanded ? "收起 " : "展开 ") + item.activityTitle)
            if expanded {
                Divider().opacity(0.4)
                if prose {
                    ScrollView { MarkdownContent(text: String(output.prefix(24000))).padding(12) }.frame(maxHeight: 300)
                } else {
                    HStack(spacing: 4) {
                        if !item.input.isEmpty { tabButton("输入", "input") }
                        if !output.isEmpty { tabButton("结果", "output") }
                        Spacer()
                        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(content, forType: .string); copied = true } label: { Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc") }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).padding(.top, 7)
                    if content.isEmpty { Text(item.running ? "等待工具返回…" : "没有文本输出").font(.system(size: 11)).foregroundStyle(.tertiary).padding(12) }
                    else { ChatCodeView(text: String(content.prefix(48000)), language: tab == "input" ? "json" : "log", label: tab == "input" ? "工具输入" : "工具结果").frame(height: min(280, max(54, CGFloat(content.prefix(48000).filter { $0 == "\n" }.count + 1) * 20 + 24))) }
                    if content.count > 48000 { Text("显示前 48,000 字符 · 复制可获取完整内容").font(.system(size: 10)).foregroundStyle(.tertiary).padding(10) }
                }
            }
        }.background(expanded ? Color.primary.opacity(0.025) : .clear, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(expanded ? Color.primary.opacity(0.07) : .clear))
    }
    private func tabButton(_ title: String, _ id: String) -> some View { Button { tab = id; copied = false } label: { Text(title).font(.system(size: 10, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 4).background(tab == id ? Color.primary.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 5)) }.buttonStyle(.plain).foregroundStyle(tab == id ? .primary : .secondary) }
}
