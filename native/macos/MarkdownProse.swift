import SwiftUI

// Block layout stays native so selection, accessibility, and text scaling work in chat.
struct MarkdownProse: View, Equatable {
    let text: String
    var body: some View {
        let blocks = ProseBlock.parse(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                Group {
                    switch block {
                    case let .heading(level, text):
                        InlineProse(text: text).font(.system(size: level == 1 ? 19 : level == 2 ? 16.5 : 14.5, weight: .semibold)).lineSpacing(3)
                    case let .paragraph(text):
                        InlineProse(text: text).font(DS.Font.reading).lineSpacing(5)
                    case let .list(rows):
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(row.marker).font(.system(size: row.marker == "•" ? 14 : 13.5, weight: row.marker == "•" ? .bold : .regular)).monospacedDigit().foregroundStyle(.tertiary).frame(minWidth: 14, alignment: .trailing)
                                    InlineProse(text: row.text).font(DS.Font.reading).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(.leading, CGFloat(min(4, row.indent)) * 18)
                            }
                        }
                    case let .quote(text):
                        InlineProse(text: text).font(DS.Font.reading).lineSpacing(5).foregroundStyle(.secondary).padding(.leading, 14).padding(.vertical, 2)
                            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.14)).frame(width: 3) }
                    case let .table(rows):
                        ProseTable(rows: rows)
                    case .divider:
                        Divider().opacity(0.6).padding(.vertical, 6)
                    }
                }.padding(.top, index == 0 ? 0 : Self.spacing(before: block, after: blocks[index - 1]))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension MarkdownProse {
    /// Headings get room above them; consecutive body blocks stay close together.
    static func spacing(before block: ProseBlock, after previous: ProseBlock) -> CGFloat {
        if case let .heading(level, _) = block { return level <= 2 ? 22 : 16 }
        if case .heading = previous { return 8 }
        return 12
    }
}
private struct InlineProse: View {
    let text: String
    var body: some View {
        Text(InlineMarkdownCache.render(text))
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
// Keep completed paragraphs out of the Markdown parser during streaming and
// composer edits. Both cost and count are bounded; large tool output is excluded.
private enum InlineMarkdownCache {
    private final class Entry { let text: AttributedString; init(_ text: AttributedString) { self.text = text } }
    private static let cache: NSCache<NSString, Entry> = { let c = NSCache<NSString, Entry>(); c.countLimit = 512; c.totalCostLimit = 2 * 1024 * 1024; return c }()
    static func render(_ text: String) -> AttributedString {
        if let found = cache.object(forKey: text as NSString) { return found.text }
        var value = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        // Inline code reads as code: monospaced, tinted, slightly smaller than body text.
        for run in value.runs where run.inlinePresentationIntent?.contains(.code) == true {
            value[run.range].font = .system(size: 12.5, design: .monospaced)
            value[run.range].backgroundColor = DS.inlineCode
            value[run.range].foregroundColor = Color.adaptive(0x8A3B2E, 0xF0A58F)
        }
        for run in value.runs where run.link != nil { value[run.range].foregroundColor = .agentAccent; value[run.range].underlineStyle = .single }
        if text.utf8.count < 65536 { cache.setObject(Entry(value), forKey: text as NSString, cost: max(128, text.utf8.count * 8)) }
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
                            InlineProse(text: column < row.count ? row[column] : "").font(.system(size: 12.5, weight: index == 0 ? .semibold : .regular)).lineSpacing(3)
                                .frame(width: width - 24, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
                        }
                    }.background(index == 0 ? DS.codeSurface : .clear)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.hairline))
        }
    }
}
enum ProseBlock {
    struct ListRow { var marker: String; var text: String; var indent: Int }
    case heading(Int, String), paragraph(String), list([ListRow]), quote(String), table([[String]]), divider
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
