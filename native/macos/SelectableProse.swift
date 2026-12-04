import SwiftUI
import AppKit

/// Reply prose as one read-only text view, so a selection runs across headings, paragraphs and
/// list items like a web page: one continuous highlight, double-click word, triple-click paragraph,
/// shift-click to extend. Tables and dividers stay SwiftUI blocks between the text runs.
struct SelectableProse: View, Equatable {
    let text: String
    var body: some View {
        let runs = ProseRun.runs(ProseBlock.blocks(text))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(runs.enumerated()), id: \.offset) { index, run in
                Group {
                    switch run {
                    case let .text(blocks): ProseTextView(blocks: blocks)
                    case let .block(block): MarkdownProse(text: block.source).equatable()
                    }
                }.padding(.top, index == 0 ? 0 : DS.Reading.paragraph)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum ProseRun {
    case text([ProseBlock]), block(ProseBlock)
    static func runs(_ blocks: [ProseBlock]) -> [ProseRun] {
        var result: [ProseRun] = [], pending: [ProseBlock] = []
        for block in blocks {
            switch block {
            case .table, .divider:
                if !pending.isEmpty { result.append(.text(pending)); pending = [] }
                result.append(.block(block))
            default: pending.append(block)
            }
        }
        if !pending.isEmpty { result.append(.text(pending)) }
        return result
    }
}

extension ProseBlock {
    /// Markdown that renders back to this block, for the blocks shown by `MarkdownProse`.
    var source: String {
        switch self {
        case let .table(rows): return rows.enumerated().map { index, row in "| " + row.joined(separator: " | ") + " |" + (index == 0 ? "\n|" + String(repeating: " --- |", count: row.count) : "") }.joined(separator: "\n")
        case .divider: return "---"
        case let .heading(level, text): return String(repeating: "#", count: level) + " " + text
        case let .paragraph(text): return text
        case let .quote(text): return "> " + text
        case let .list(rows): return rows.map { String(repeating: "  ", count: $0.indent) + ($0.marker == "•" ? "-" : $0.marker) + " " + $0.text }.joined(separator: "\n")
        }
    }
}

/// Builds the attributed text for a run of prose blocks with the transcript's reading metrics.
enum ProseAttributes {
    private static let cache: NSCache<NSString, NSAttributedString> = { let c = NSCache<NSString, NSAttributedString>(); c.countLimit = 256; return c }()
    static func string(_ blocks: [ProseBlock], dark: Bool) -> NSAttributedString {
        let key = ((dark ? "d/" : "l/") + blocks.map(\.source).joined(separator: "\u{1E}")) as NSString
        if let found = cache.object(forKey: key) { return found }
        let out = NSMutableAttributedString()
        let ink = NSColor.labelColor.withAlphaComponent(0.9), muted = NSColor.secondaryLabelColor
        for (index, block) in blocks.enumerated() {
            let gap: CGFloat = index == 0 ? 0 : MarkdownProse.spacing(before: block, after: blocks[index - 1])
            switch block {
            case let .heading(level, text):
                let size: CGFloat = level == 1 ? 21 : level == 2 ? 18.5 : 16.5
                out.append(line(text, font: .systemFont(ofSize: size, weight: .semibold), color: ink, spacing: 4, before: gap))
            case let .paragraph(text):
                out.append(line(text, font: .systemFont(ofSize: DS.Reading.size), color: ink, spacing: DS.Reading.lineSpacing, before: gap))
            case let .quote(text):
                out.append(line(text, font: .systemFont(ofSize: DS.Reading.size), color: muted, spacing: DS.Reading.lineSpacing, before: gap, indent: 14))
            case let .list(rows):
                for (row, item) in rows.enumerated() {
                    let indent = CGFloat(min(4, item.indent)) * 18, marker = item.marker == "•" ? "•" : item.marker
                    let hang = indent + (marker == "•" ? 16 : 22)
                    out.append(line(marker + "\t" + item.text, font: .systemFont(ofSize: DS.Reading.size), color: ink, spacing: DS.Reading.lineSpacing,
                                    before: row == 0 ? gap : DS.Reading.listItem, indent: indent, hang: hang))
                }
            case .table, .divider: break
            }
        }
        // The last paragraph's newline would add an empty line below the text.
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        cache.setObject(out, forKey: key)
        return out
    }
    private static func line(_ markdown: String, font: NSFont, color: NSColor, spacing: CGFloat, before: CGFloat, indent: CGFloat = 0, hang: CGFloat? = nil) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = spacing; style.paragraphSpacingBefore = before
        style.firstLineHeadIndent = indent; style.headIndent = hang ?? indent
        if let hang { style.tabStops = [NSTextTab(textAlignment: .left, location: hang)]; style.defaultTabInterval = hang }
        let inline = NSMutableAttributedString(InlineMarkdownCache.render(markdown))
        let whole = NSRange(location: 0, length: inline.length)
        inline.enumerateAttributes(in: whole) { attributes, range, _ in
            var values: [NSAttributedString.Key: Any] = [.paragraphStyle: style, .kern: DS.Reading.tracking]
            let intent = attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? Int ?? 0
            if intent & Int(InlinePresentationIntent.code.rawValue) != 0 {
                values[.font] = NSFont.monospacedSystemFont(ofSize: DS.Reading.code, weight: .regular)
                values[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.06)
                values[.foregroundColor] = color
            } else {
                var traits: NSFontDescriptor.SymbolicTraits = []
                if intent & Int(InlinePresentationIntent.stronglyEmphasized.rawValue) != 0 { traits.insert(.bold) }
                if intent & Int(InlinePresentationIntent.emphasized.rawValue) != 0 { traits.insert(.italic) }
                let base = traits.contains(.bold) ? NSFont.systemFont(ofSize: font.pointSize, weight: .semibold) : font
                values[.font] = traits.contains(.italic) ? NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.italic), size: base.pointSize) ?? base : base
                values[.foregroundColor] = attributes[.link] != nil ? NSColor.linkColor : color
            }
            if attributes[.link] != nil { values[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            inline.addAttributes(values, range: range)
        }
        inline.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style, .font: font]))
        return inline
    }
}

/// A read-only `NSTextView` that reports its laid-out height, so it can sit inside a SwiftUI stack.
private struct ProseTextView: NSViewRepresentable {
    let blocks: [ProseBlock]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> FittingTextView {
        let view = FittingTextView()
        view.isEditable = false; view.isSelectable = true; view.drawsBackground = false; view.isRichText = true
        view.textContainerInset = .zero; view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false; view.isHorizontallyResizable = false
        view.selectedTextAttributes = [.backgroundColor: NSColor(DS.textSelection).withAlphaComponent(0.28)]
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return view
    }
    func updateNSView(_ view: FittingTextView, context: Context) {
        context.coordinator.open = openURL
        let value = ProseAttributes.string(blocks, dark: scheme == .dark)
        if view.textStorage?.isEqual(to: value) != true {
            let selection = view.selectedRanges
            view.textStorage?.setAttributedString(value)
            if selection.allSatisfy({ NSMaxRange($0.rangeValue) <= value.length }) { view.selectedRanges = selection }
            view.invalidateIntrinsicContentSize()
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: FittingTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: view.height(for: width))
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var open: OpenURLAction?
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:)) else { return false }
            open?(url); return true
        }
    }
}

final class FittingTextView: NSTextView {
    func height(for width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        if abs(container.size.width - width) > 0.5 { container.size = NSSize(width: width, height: .greatestFiniteMagnitude) }
        layout.ensureLayout(for: container)
        var used = layout.usedRect(for: container).height
        if layout.extraLineFragmentTextContainer != nil { used -= layout.extraLineFragmentRect.height }
        return ceil(max(0, used))
    }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: height(for: bounds.width > 0 ? bounds.width : 600)) }
    /// Scrolling belongs to the transcript, not to this text view.
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}
