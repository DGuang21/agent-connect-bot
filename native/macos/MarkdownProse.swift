import SwiftUI

// Block layout stays native so selection, accessibility, and text scaling work in chat.
struct MarkdownProse: View, Equatable {
    let text: String
    var body: some View {
        let blocks = ProseBlock.blocks(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                ProseBlockView(block: block, top: index == 0 ? 0 : Self.spacing(before: block, after: blocks[index - 1])).equatable()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
// Completed blocks compare equal while a reply streams, so SwiftUI only re-renders the growing tail.
private struct ProseBlockView: View, Equatable {
    let block: ProseBlock
    let top: CGFloat
    var body: some View {
                Group {
                    switch block {
                    case let .heading(level, text):
                        InlineProse(text: text).font(.system(size: level == 1 ? 21 : level == 2 ? 18.5 : 16.5, weight: .semibold)).lineSpacing(4)
                    case let .paragraph(text):
                        InlineProse(text: text).font(DS.Font.reading).lineSpacing(DS.Reading.lineSpacing)
                    case let .list(rows):
                        VStack(alignment: .leading, spacing: DS.Reading.listItem) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(row.marker).font(.system(size: DS.Reading.size, weight: row.marker == "•" ? .bold : .regular)).monospacedDigit().foregroundStyle(row.marker == "•" ? Color.primary.opacity(0.9) : DS.textMuted).frame(minWidth: 14, alignment: .trailing)
                                    InlineProse(text: row.text).font(DS.Font.reading).lineSpacing(DS.Reading.lineSpacing).frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(.leading, CGFloat(min(4, row.indent)) * 18)
                            }
                        }
                    case let .quote(text):
                        InlineProse(text: text).font(DS.Font.reading).lineSpacing(DS.Reading.lineSpacing).foregroundStyle(.secondary).padding(.leading, 14).padding(.vertical, 2)
                            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.14)).frame(width: 3) }
                    case let .table(rows):
                        ProseTable(rows: rows)
                    case .divider:
                        Divider().opacity(0.6).padding(.vertical, 6)
                    }
                }.padding(.top, top)
    }
}
extension MarkdownProse {
    /// Headings get room above them; consecutive body blocks stay close together.
    static func spacing(before block: ProseBlock, after previous: ProseBlock) -> CGFloat {
        if case let .heading(level, _) = block { return level <= 2 ? 26 : 20 }
        if case .heading = previous { return 10 }
        return DS.Reading.paragraph
    }
}
private struct InlineProse: View {
    let text: String
    var body: some View {
        Text(InlineMarkdownCache.render(text)).tracking(DS.Reading.tracking)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
// Keep completed paragraphs out of the Markdown parser during streaming and
// composer edits. Both cost and count are bounded; large tool output is excluded.
enum InlineMarkdownCache {
    private final class Entry { let text: AttributedString; init(_ text: AttributedString) { self.text = text } }
    private static let cache: NSCache<NSString, Entry> = { let c = NSCache<NSString, Entry>(); c.countLimit = 512; c.totalCostLimit = 2 * 1024 * 1024; return c }()
    private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    static func render(_ text: String, markdown: Bool = true) -> AttributedString {
        let key = ((markdown ? "md/" : "text/") + text) as NSString
        if let found = cache.object(forKey: key) { return found.text }
        var value = markdown ? ((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)) : AttributedString(text)
        // Inline code as in Kimi Code: body colour on a faint fill, monospaced, a touch smaller.
        for run in value.runs where run.inlinePresentationIntent?.contains(.code) == true {
            value[run.range].font = .system(size: DS.Reading.code, design: .monospaced)
            value[run.range].backgroundColor = DS.inlineCode
        }
        if text.contains("://") || text.localizedCaseInsensitiveContains("www.") {
            let plain = String(value.characters)
            for hit in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
                guard let url = hit.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                      let indices = Range(hit.range, in: plain), let range = Range(indices, in: value),
                      value[range].runs.allSatisfy({ $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true }) else { continue }
                value[range].link = url
            }
        }
        for run in value.runs where run.link != nil { value[run.range].foregroundColor = Color(nsColor: .linkColor); value[run.range].underlineStyle = .single }
        if text.utf8.count < 65536 { cache.setObject(Entry(value), forKey: key, cost: max(128, text.utf8.count * 8)) }
        return value
    }
}
private struct ProseTable: View {
    let rows: [[String]]
    private var widths: [CGFloat] {
        (0..<(rows.map(\.count).max() ?? 0)).map { column in
            CGFloat(min(240, max(100, (rows.map { column < $0.count ? $0[column].count : 0 }.max() ?? 0) * 7 + 24)))
        }
    }
    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().opacity(0.5) }
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(widths.enumerated()), id: \.offset) { column, width in
                            InlineProse(text: column < row.count ? row[column] : "").font(.system(size: 13.5, weight: index == 0 ? .semibold : .regular)).lineSpacing(4)
                                .frame(width: width - 24, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
                        }
                    }.background(index == 0 ? DS.codeSurface : .clear)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.hairline))
        }
    }
}
final class MarkdownParseBox<Value> { let value: Value; init(_ value: Value) { self.value = value } }
enum ProseBlock: Equatable {
    struct ListRow: Equatable { var marker: String; var text: String; var indent: Int }
    case heading(Int, String), paragraph(String), list([ListRow]), quote(String), table([[String]]), divider
    private static let cache: NSCache<NSString, MarkdownParseBox<[ProseBlock]>> = { let c = NSCache<NSString, MarkdownParseBox<[ProseBlock]>>(); c.countLimit = 256; c.totalCostLimit = 8 * 1024 * 1024; return c }()
    /// Every construct ends at a blank line, so parse(a + "\n\n" + b) == parse(a) + parse(b).
    /// The prefix before the last blank line is cached, and a streaming reply only re-parses its tail.
    static func blocks(_ text: String) -> [ProseBlock] {
        if let found = cache.object(forKey: text as NSString) { return found.value }
        guard !text.utf8.contains(13), let (head, tail) = splitAtLastBlankLine(text) else { return store(parse(text), for: text) }
        return store(headBlocks(head) + parse(tail), for: text)
    }
    private static func headBlocks(_ head: String) -> [ProseBlock] {
        if let found = cache.object(forKey: head as NSString) { return found.value }
        // One level of reuse covers a stream that just closed another paragraph; anything else parses once.
        if let (prefix, rest) = splitAtLastBlankLine(head), let found = cache.object(forKey: prefix as NSString) {
            return store(found.value + parse(rest), for: head)
        }
        return store(parse(head), for: head)
    }
    static func splitAtLastBlankLine(_ text: String) -> (String, String)? {
        let bytes = text.utf8
        var index = bytes.endIndex
        while index > bytes.startIndex {
            let previous = bytes.index(before: index)
            if bytes[previous] == 10, previous > bytes.startIndex, bytes[bytes.index(before: previous)] == 10 {
                return (String(decoding: bytes[..<bytes.index(before: previous)], as: UTF8.self), String(decoding: bytes[index...], as: UTF8.self))
            }
            index = previous
        }
        return nil
    }
    private static func store(_ blocks: [ProseBlock], for text: String) -> [ProseBlock] {
        if text.utf8.count < 1 << 20 { cache.setObject(MarkdownParseBox(blocks), forKey: text as NSString, cost: max(128, text.utf8.count * 2)) }
        return blocks
    }
    static func parse(_ text: String) -> [ProseBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [ProseBlock] = [], index = 0, paragraph: [String] = []
        func flush() { if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] } }
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); index += 1; continue }
            if index + 1 < lines.count, line.contains("|"), tableSeparator(lines[index + 1]) {
                flush(); var rows = [cells(line)]; index += 2
                while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty { rows.append(cells(lines[index])); index += 1 }
                blocks.append(.table(rows)); continue
            }
            if ["---", "***", "___"].contains(line) { flush(); blocks.append(.divider) }
            else if let space = line.firstIndex(of: " "), line.prefix(upTo: space).allSatisfy({ $0 == "#" }), (1...6).contains(line.distance(from: line.startIndex, to: space)) {
                flush(); blocks.append(.heading(line.distance(from: line.startIndex, to: space), String(line[line.index(after: space)...])))
            } else if var row = listRow(lines[index]) {
                flush(); var rows = [ListRow]()
                while true {
                    index += 1
                    while index < lines.count, lines[index].hasPrefix("  "), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty, listRow(lines[index]) == nil {
                        row.text += "\n" + lines[index].trimmingCharacters(in: .whitespaces); index += 1
                    }
                    rows.append(row)
                    guard index < lines.count, let next = listRow(lines[index]) else { break }; row = next
                }
                blocks.append(.list(rows)); continue
            } else if line.hasPrefix(">") {
                flush(); var quoted: [String] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") { quoted.append(String(lines[index].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces)); index += 1 }
                blocks.append(.quote(quoted.joined(separator: "\n"))); continue
            } else { paragraph.append(lines[index]) }
            index += 1
        }
        flush(); return blocks
    }
    private static let listPattern = try! NSRegularExpression(pattern: #"^(\s*)([-*+]|\d+[.)])\s+(.*)$"#)
    private static func listRow(_ line: String) -> ListRow? {
        guard let match = listPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), let a = Range(match.range(at: 1), in: line), let b = Range(match.range(at: 2), in: line), let c = Range(match.range(at: 3), in: line) else { return nil }
        let marker = String(line[b]), content = String(line[c])
        if content.hasPrefix("[ ] ") || content.hasPrefix("[x] ") || content.hasPrefix("[X] ") { return ListRow(marker: content.hasPrefix("[ ]") ? "☐" : "☑", text: String(content.dropFirst(4)), indent: line[a].count / 2) }
        return ListRow(marker: ["-", "*", "+"].contains(marker) ? "•" : marker, text: content, indent: line[a].count / 2)
    }
    private static func cells(_ line: String) -> [String] {
        var value = line.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("|") { value.removeFirst() }; if value.hasSuffix("|") { value.removeLast() }
        return value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    private static func tableSeparator(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        let values = cells(line)
        return !values.isEmpty && values.allSatisfy { value in let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: ":")); return trimmed.count >= 3 && trimmed.allSatisfy { $0 == "-" } }
    }
}
