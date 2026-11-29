import SwiftUI

struct TokenModelMapping: View {
    @ObservedObject var store: TokenStatistics
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private struct Row: Identifiable { let id: String; let provider: String; let raw: String; let total: Double }
    private var rows: [Row] {
        Dictionary(grouping: store.visibleRecords.filter { $0.model != "未归属模型" && !$0.model.isEmpty }, by: { $0.provider + "|" + $0.model }).map { id, rows in Row(id: id, provider: rows[0].provider, raw: rows[0].model, total: rows.reduce(0) { $0 + $1.total }) }.filter { query.isEmpty || $0.raw.localizedCaseInsensitiveContains(query) }.sorted { $0.total > $1.total }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("模型映射与价格").font(.system(size: 21, weight: .semibold)); Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
            Text("自动合并配置别名、提供商前缀和名称变体。自定义映射按客户端生效，不会改写原始记录。").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField("搜索原始模型名称", text: $query).textFieldStyle(.roundedBorder)
            HStack { Text("客户端 / 原始名称"); Spacer(); Text("标准模型 / 官方单价 · USD / 1M") }.font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        let canonical = TokenModels.resolve(row.raw, provider: row.provider, aliases: store.aliases)
                        let price = TokenPricing.byModel[canonical]
                        HStack(alignment: .top, spacing: 15) {
                            VStack(alignment: .leading, spacing: 4) { Text(row.raw).font(.system(size: 12, weight: .medium)); Text(row.provider).font(.system(size: 10)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 5) {
                                Menu {
                                    Button("自动匹配") { store.mapModel(provider: row.provider, raw: row.raw, target: nil) }
                                    Divider()
                                    ForEach(TokenPricing.catalog.sorted { $0.model < $1.model }, id: \.model) { item in
                                        Button { store.mapModel(provider: row.provider, raw: row.raw, target: item.model) } label: { if canonical == item.model { Label(item.model, systemImage: "checkmark") } else { Text(item.model) } }
                                    }
                                } label: { Text(canonical == row.raw && price == nil ? "待匹配 · " + canonical : canonical).font(.system(size: 11, weight: .medium)).lineLimit(1) }.menuStyle(.borderlessButton).fixedSize()
                                if let price {
                                    Link("输入 \(price.input.formatted()) · 输出 \(price.output.formatted()) · 缓存 \(price.cache.formatted())", destination: URL(string: price.source)!).font(.system(size: 10)).foregroundStyle(CombatColor.cyan)
                                } else { Text("暂无已核验的官方价格").font(.system(size: 10)).foregroundStyle(.secondary) }
                            }
                        }.padding(.vertical, 12)
                        Divider().opacity(0.5)
                    }
                }
            }
            Text("官方标价核验：\(TokenPricing.verified) · USD · 短上下文 / 最短缓存 TTL；Fast、Highspeed 按对应档位，DeepSeek 按峰时。未提供写入拆分时按普通输入。仅为 API 等价估算，不代表订阅或代理实际扣费。").font(.system(size: 10)).foregroundStyle(.secondary)
            Text("元数据补全的模型参与计价，标注“按当前会话模型估算”。已知输入、输出和缓存分别计价；未拆分的 Token 按该档位最低与最高单价的中点估算；补齐用量后自动更新。").font(.system(size: 10)).foregroundStyle(.secondary)
        }.padding(24).frame(width: 720, height: 600).background(Color.adaptive(0xFAF7F5, 0x10161E))
    }
}
