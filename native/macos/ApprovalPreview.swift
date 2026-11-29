import SwiftUI

/// What an approval will run or change: a command line, structured input, or file diffs.
struct ApprovalPreview: View {
    let value: Any?
    @State private var expanded = false
    private var files: [DiffFile] { (value as? [[String: Any]]).map(DiffFile.fromChanges) ?? (value as? [String: Any]).map { dict in dict.compactMap { path, change -> DiffFile? in
        guard let c = change as? [String: Any] else { return nil }
        return DiffFile.fromChanges([["path": path, "kind": c["type"].map { ["type": $0] } ?? ["type": "update"], "diff": c["unified_diff"] ?? c["diff"] ?? c["content"] ?? ""]]).first } } ?? [] }
    private var text: String {
        if let string = value as? String { return string }
        if let list = value as? [String] { return list.joined(separator: " ") }
        if let value, !(value is NSNull), let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]) { return String(decoding: data, as: UTF8.self) }
        return ""
    }
    var body: some View {
        let diffs = files.filter { !$0.patch.isEmpty }
        if !diffs.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                ForEach(diffs.prefix(expanded ? 20 : 3)) { file in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(file.path).font(DS.Font.mono).lineLimit(1).truncationMode(.head); Spacer(); Text("+\(file.additions)").foregroundStyle(.green); Text("−\(file.deletions)").foregroundStyle(.red) }.font(DS.Font.captionStrong)
                        Text(String(file.patch.prefix(expanded ? 8000 : 900))).font(DS.Font.mono).textSelection(.enabled).lineLimit(expanded ? nil : 10)
                    }.padding(DS.Space.s).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: DS.Radius.s))
                }
                if diffs.count > 3 || diffs.contains(where: { $0.patch.count > 900 }) { Button(expanded ? "收起" : "展开全部改动") { expanded.toggle() }.buttonStyle(.link).font(DS.Font.caption) }
            }
        } else if !text.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(text.prefix(expanded ? 20000 : 600))).font(DS.Font.mono).textSelection(.enabled).lineLimit(expanded ? nil : 8)
                    .padding(DS.Space.s).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: DS.Radius.s))
                if text.count > 600 || text.split(separator: "\n").count > 8 { Button(expanded ? "收起" : "展开全部") { expanded.toggle() }.buttonStyle(.link).font(DS.Font.caption) }
            }
        }
    }
}
