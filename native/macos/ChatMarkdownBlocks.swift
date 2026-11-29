import Foundation

enum ChatMarkdownBlock: Equatable {
    case prose(String)
    case code(language: String, text: String, complete: Bool)
    static func parse(_ text: String) -> [Self] {
        var result: [Self] = [], prose: [String] = [], code: [String] = []
        var fence: Character?, fenceLength = 0, language = ""
        func flush() { if !prose.isEmpty { result.append(.prose(prose.joined(separator: "\n"))); prose = [] } }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                let count = trimmed.prefix(while: { $0 == marker }).count
                if count >= fenceLength, trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    result.append(.code(language: language, text: code.joined(separator: "\n"), complete: true)); code = []; fence = nil
                } else { code.append(line) }
            } else if let marker = trimmed.first, marker == "`" || marker == "~", trimmed.prefix(while: { $0 == marker }).count >= 3 {
                let count = trimmed.prefix(while: { $0 == marker }).count
                let info = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
                // Inline triple backticks are prose, not a fenced code block.
                if marker == "`", info.contains("`") { prose.append(line); continue }
                flush(); fence = marker; fenceLength = count; language = info
            } else { prose.append(line) }
        }
        if fence != nil { result.append(.code(language: language, text: code.joined(separator: "\n"), complete: false)) }
        flush(); return result
    }
}
