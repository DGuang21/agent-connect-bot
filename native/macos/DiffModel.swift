import SwiftUI
import AppKit

/// One file in a unified diff. Mirrors src/core/diff.ts.
struct DiffFile: Identifiable, Equatable {
    enum Kind: String { case add, delete, update, rename }
    var path: String; var oldPath: String?; var kind: Kind; var additions = 0; var deletions = 0; var patch = ""
    var id: String { (oldPath ?? "") + "→" + path }
    static func parse(_ text: String) -> [DiffFile] {
        var files: [DiffFile] = [], current: DiffFile?, lines: [String] = []
        func strip(_ v: Substring) -> String { var s = String(v).trimmingCharacters(in: CharacterSet(charactersIn: "\"")); if s.hasPrefix("a/") || s.hasPrefix("b/") { s.removeFirst(2) }; return s }
        func flush() { if var f = current { f.patch = lines.joined(separator: "\n"); files.append(f) }; current = nil; lines = [] }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("diff --git ") {
                flush(); let parts = line.dropFirst(11).split(separator: " ")
                current = DiffFile(path: parts.count > 1 ? strip(parts[parts.count - 1]) : "", oldPath: parts.first.map(strip), kind: .update); lines.append(line); continue
            }
            if current == nil, line.hasPrefix("--- ") { current = DiffFile(path: "", kind: .update) }
            guard current != nil else { continue }
            lines.append(line)
            if line.hasPrefix("new file mode") { current!.kind = .add }
            else if line.hasPrefix("deleted file mode") { current!.kind = .delete }
            else if line.hasPrefix("rename to ") { current!.kind = .rename; current!.path = String(line.dropFirst(10)) }
            else if line.hasPrefix("+++ ") { let p = line.dropFirst(4).trimmingCharacters(in: .whitespaces); if p != "/dev/null" { current!.path = strip(Substring(p)) } }
            else if line.hasPrefix("--- ") { let p = line.dropFirst(4).trimmingCharacters(in: .whitespaces); if p == "/dev/null" { current!.kind = .add } else if current!.oldPath == nil { current!.oldPath = strip(Substring(p)) } }
            else if line.hasPrefix("+") { current!.additions += 1 }
            else if line.hasPrefix("-") { current!.deletions += 1 }
        }
        flush()
        return files.map { f in
            var f = f; if f.path.isEmpty { f.path = f.oldPath ?? "未命名文件" }
            if f.kind == .update, let old = f.oldPath, old != f.path { f.kind = .rename }
            if f.oldPath == f.path { f.oldPath = nil }
            return f
        }
    }
    /// Codex `fileChange.changes[]` (path, kind, diff) without git headers.
    static func fromChanges(_ changes: [[String: Any]]) -> [DiffFile] {
        changes.compactMap { c in
            guard let path = c["path"] as? String else { return nil }
            let kind = c["kind"] as? [String: Any], type = kind?["type"] as? String, moved = (kind?["move_path"] ?? kind?["movePath"]) as? String
            let body = (c["diff"] as? String ?? "").split(separator: "\n", omittingEmptySubsequences: false)
            return DiffFile(path: moved ?? path, oldPath: moved == nil ? nil : path, kind: type == "add" ? .add : type == "delete" ? .delete : moved != nil ? .rename : .update,
                            additions: body.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count, deletions: body.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count, patch: c["diff"] as? String ?? "")
        }
    }
}

extension DiffFile {
    /// Line patch between two texts (mirrors src/core/diff.ts textPatch).
    static func textPatch(_ old: String, _ new: String) -> String {
        let a = old.isEmpty ? [] : old.components(separatedBy: "\n"), b = new.isEmpty ? [] : new.components(separatedBy: "\n")
        guard a.count * b.count <= 4_000_000 else { return (a.map { "-" + $0 } + b.map { "+" + $0 }).joined(separator: "\n") }
        var dp = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        if !a.isEmpty && !b.isEmpty { for i in stride(from: a.count - 1, through: 0, by: -1) { for j in stride(from: b.count - 1, through: 0, by: -1) { dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1]) } } }
        var ops: [String] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] { ops.append(" " + a[i]); i += 1; j += 1 }
            else if i < a.count, j >= b.count || dp[i + 1][j] >= dp[i][j + 1] { ops.append("-" + a[i]); i += 1 }
            else { ops.append("+" + b[j]); j += 1 }
        }
        var out: [String] = [], gap = false
        for (k, op) in ops.enumerated() {
            let near = ops[max(0, k - 3)..<min(ops.count, k + 4)].contains { !$0.hasPrefix(" ") }
            if !op.hasPrefix(" ") || near { if gap { out.append("@@") }; gap = false; out.append(op) } else { gap = true }
        }
        return (out.first == "@@" ? "" : "@@\n") + out.joined(separator: "\n")
    }
    /// File-editing tools whose arguments describe the change (Kimi, Claude-style names).
    static func fromToolCall(name: String, input: [String: Any]) -> [DiffFile] {
        guard let path = (input["file_path"] ?? input["path"]) as? String, !path.isEmpty else { return [] }
        func file(_ kind: Kind, _ patch: String) -> DiffFile {
            let lines = patch.split(separator: "\n", omittingEmptySubsequences: false)
            return DiffFile(path: path, kind: kind, additions: lines.filter { $0.hasPrefix("+") }.count, deletions: lines.filter { $0.hasPrefix("-") }.count, patch: patch)
        }
        switch name {
        case "Write", "WriteFile", "write_file": return [file(.add, textPatch("", input["content"] as? String ?? ""))]
        case "Edit", "StrReplace", "StrReplaceFile", "str_replace", "edit_file":
            let old = (input["old_string"] ?? input["oldString"] ?? input["old_str"] ?? input["oldStr"]) as? String, new = (input["new_string"] ?? input["newString"] ?? input["new_str"] ?? input["newStr"]) as? String
            return old == nil && new == nil ? [] : [file(.update, textPatch(old ?? "", new ?? ""))]
        case "MultiEdit":
            let edits = input["edits"] as? [[String: Any]] ?? []
            return edits.isEmpty ? [] : [file(.update, edits.map { textPatch($0["old_string"] as? String ?? "", $0["new_string"] as? String ?? "") }.joined(separator: "\n"))]
        default: return []
        }
    }
}
