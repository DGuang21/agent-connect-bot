import SwiftUI

// Block layout stays native so selection, accessibility, and text scaling work in chat.
struct MarkdownProse: View, Equatable {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(ProseBlock.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .heading(level, text):
                    InlineProse(text: text).font(.system(size: level == 1 ? 21 : level == 2 ? 18 : 15, weight: .semibold)).padding(.top, 7)
                case let .paragraph(text):
                    InlineProse(text: text).font(.system(size: 14)).lineSpacing(6)
                case let .list(rows):
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Text(row.marker).font(.system(size: 12)).foregroundStyle(.secondary).frame(minWidth: 12, alignment: .trailing)
                                InlineProse(text: row.text).font(.system(size: 14)).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.leading, CGFloat(min(4, row.indent)) * 12)
                        }
                    }
                case let .quote(text):
                    InlineProse(text: text).font(.system(size: 13)).lineSpacing(5).foregroundStyle(.secondary).padding(.leading, 13).padding(.vertical, 3)
                        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(Color.agentAccent.opacity(0.25)).frame(width: 2) }
                case let .table(rows):
                    ProseTable(rows: rows)
                case .divider:
                    Divider().opacity(0.5).padding(.vertical, 5)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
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
        let value = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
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
                            InlineProse(text: column < row.count ? row[column] : "").font(.system(size: 12, weight: index == 0 ? .semibold : .regular)).lineSpacing(4)
                                .frame(width: width - 24, alignment: .leading).padding(12)
                        }
                    }.background(index == 0 ? Color.primary.opacity(0.04) : .clear)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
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
