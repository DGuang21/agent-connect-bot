import Foundation

// MarkdownProse.swift also holds SwiftUI views that need the whole app, so compile only the parser:
// python3 -c "s=open('native/macos/MarkdownProse.swift').read(); open('/tmp/ProseBlockOnly.swift','w').write('import Foundation\\n'+s[s.index('final class MarkdownParseBox'):])"
// swiftc -parse-as-library /tmp/ProseBlockOnly.swift tests/markdown-blocks.swift -o /tmp/t_md && /tmp/t_md
@main struct MarkdownBlockChecks {
    static func main() {
        let document = """
        # Title

        First paragraph with `code` and a [link](a.md).
        Second line of the same paragraph.

        - one
        - two
          continued

        1. first
        2. second


        > quoted
        > more

        | a | b |
        | --- | --- |
        | 1 | 2 |

        ---

        Tail paragraph\r\n\r\nwith CRLF
        \n\n\n
        Last.
        """
        // Streaming: every prefix must match a full parse, including cached prefix reuse.
        var prefix = ""
        for character in document {
            prefix.append(character)
            precondition(ProseBlock.blocks(prefix) == ProseBlock.parse(prefix), "mismatch at \(prefix.count)")
        }
        precondition(ProseBlock.blocks(document) == ProseBlock.parse(document))
        precondition(ProseBlock.splitAtLastBlankLine("a\n\nb\n\nc")! == ("a\n\nb", "c"))
        precondition(ProseBlock.splitAtLastBlankLine("a\nb") == nil)
        precondition(ProseBlock.splitAtLastBlankLine("中文\n\n表格")! == ("中文", "表格"))
        print("markdown block checks passed")
    }
}
