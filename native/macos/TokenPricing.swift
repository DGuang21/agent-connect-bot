import Foundation

struct TokenPrice {
    let model: String
    let input: Double
    let output: Double
    let cache: Double
    let write: Double
    let source: String
}
struct TokenCostEstimate {
    var lower: Double
    var upper: Double
    var unsplitTokens: Double
    var value: Double { (lower + upper) / 2 }
}
struct TokenCostTotals {
    var lower: Double = 0, upper: Double = 0, tokens: Double = 0
    var sessionTokens: Double = 0, sessionLower: Double = 0, sessionUpper: Double = 0
    var unsplitTokens: Double = 0
    mutating func add(_ estimate: TokenCostEstimate, row: TokenRecord) {
        lower += estimate.lower; upper += estimate.upper; tokens += row.total; unsplitTokens += estimate.unsplitTokens
        if row.modelBasis == "session" { sessionTokens += row.total; sessionLower += estimate.lower; sessionUpper += estimate.upper }
    }
    var value: Double { (lower + upper) / 2 }
    var amount: String { TokenPricing.amount(lower, upper) }
    var basis: String { sessionTokens > 0 ? (sessionTokens >= tokens ? "按当前会话模型估算" : "含按当前会话模型估算") : "按用量记录模型估算" }
    var detail: String { basis + (unsplitTokens > 0 ? " · 未拆分部分按单价中点估算" : " · 按已获取的用量拆分计价") }
}
enum TokenPricing {
    static let verified = "2026-11-28"
    static let openai = "https://developers.openai.com/api/docs/pricing"
    static let claude = "https://platform.claude.com/docs/en/about-claude/pricing"
    static let deepseek = "https://api-docs.deepseek.com/quick_start/pricing/"
    static let kimi = "https://platform.kimi.ai/docs/pricing/chat"
    static let glm = "https://docs.z.ai/guides/overview/pricing"
    // USD / million tokens: current Standard, short-context, shortest cache TTL.
    // This is a comparable API list-price estimate, never a subscription bill.
    static let catalog: [TokenPrice] = {
        var rows: [TokenPrice] = []
        func add(_ name: String, _ input: Double, _ output: Double, _ cache: Double, _ write: Double, _ source: String) { rows.append(TokenPrice(model: name, input: input, output: output, cache: cache, write: write, source: source)) }
        add("gpt-6.2-astra", 8, 40, 0.4, 10, openai); add("gpt-6.2-sol", 2, 10, 0.1, 2.5, openai)
        add("gpt-6-astra", 10, 50, 1, 12.5, openai); add("gpt-6.1-sol", 2, 10, 0.1, 2.5, openai)
        add("gpt-6.1-terra", 1, 5, 0.05, 1.25, openai); add("gpt-6-luna", 0.1, 0.5, 0.01, 0.125, openai)
        add("gpt-6-sol", 2, 10, 0.2, 2.5, openai); add("gpt-5.6-sol", 4, 20, 0.4, 5, "https://developers.openai.com/api/docs/models/gpt-5.6-sol?site_locale=en")
        add("gpt-5.6-terra", 2, 12, 0.2, 2.5, openai); add("gpt-5.6-luna", 0.2, 1.2, 0.02, 0.25, openai)
        // Explicit Fast IDs map to the official Fast tier, never Standard.
        for price in rows { add(price.model + "-fast", price.input * 2, price.output * 2, price.cache * 2, price.write * 2, openai) }
        add("claude-fable-5.2", 8, 40, 0.2, 10, claude); add("claude-fable-5.1", 10, 50, 0.25, 12.5, claude); add("claude-fable-5", 10, 50, 1, 12.5, claude)
        add("claude-opus-5.5", 4, 20, 0.2, 5, claude); add("claude-opus-5", 5, 25, 0.5, 6.25, claude)
        for version in ["4.8", "4.7", "4.6", "4.5"] { add("claude-opus-" + version, 5, 25, 0.5, 6.25, claude) }
        add("claude-sonnet-5.5", 2, 10, 0.1, 2.5, claude); add("claude-sonnet-5", 2, 10, 0.2, 2.5, claude)
        for version in ["4.6", "4.5", "4"] { add("claude-sonnet-" + version, 3, 15, 0.3, 3.75, claude) }
        add("claude-haiku-4.5", 1, 5, 0.1, 1.25, claude)
        // Peak rates used consistently; do not fabricate a historic peak calendar.
        add("deepseek-flash", 0.3, 1.2, 0.006, 0.3, deepseek); add("deepseek-v4-pro", 1.32, 3.96, 0.044, 1.32, deepseek)
        add("kimi-k3", 3, 15, 0.3, 3, kimi); add("kimi-k3.1-pro", 2, 10, 0.2, 2, kimi)
        add("kimi-k3.1-pro-highspeed", 4, 20, 0.2, 4, kimi)
        for version in ["5.3", "5.2", "5.1"] { add("glm-" + version, 1.4, 4.4, 0.26, 1.4, glm) }
        add("glm-5", 1, 3.2, 0.2, 1, glm); add("glm-4.7", 0.6, 2.2, 0.11, 0.6, glm)
        return rows
    }()
    static let byModel = Dictionary(uniqueKeysWithValues: catalog.map { ($0.model, $0) })
    static func estimate(_ row: TokenRecord, model: String) -> TokenCostEstimate? {
        guard row.valid, let price = byModel[model], (row.cacheWrite ?? 0).isFinite, (row.cacheWrite ?? 0) >= 0 else { return nil }
        let tolerance = max(1, row.total * 0.000001), remainder = row.total - row.input - row.output
        guard remainder >= -tolerance else { return nil }
        let cached = min(row.input, row.cached), write = min(max(0, row.input - cached), max(0, row.cacheWrite ?? 0))
        let known = ((row.input - cached - write) * price.input + cached * price.cache + write * price.write + row.output * price.output) / 1_000_000
        // The remainder has no authoritative input/output/cache split. Bound it
        // by the selected tariff's cheapest and most expensive token buckets.
        let unsplit = remainder > tolerance || row.input + row.output == 0 ? max(0, remainder) : 0
        let rates = [price.input, price.output, price.cache, price.write]
        return TokenCostEstimate(lower: known + unsplit * rates.min()! / 1_000_000, upper: known + unsplit * rates.max()! / 1_000_000, unsplitTokens: unsplit)
    }
    static func cost(_ row: TokenRecord, model: String) -> Double? {
        estimate(row, model: model)?.value
    }
    static func money(_ value: Double) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(2))) }
    static func amount(_ lower: Double, _ upper: Double) -> String {
        "≈ " + money((lower + upper) / 2)
    }
}

enum TokenModels {
    static func key(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
    static let names = Dictionary(uniqueKeysWithValues: TokenPricing.catalog.map { (key($0.model), $0.model) })
    static let knownAliases = ["deepseek-v4-flash": "deepseek-flash", "deepseek-v4-flash-vision-exp": "deepseek-flash", "gpt-5.6": "gpt-5.6-sol"]
    static func resolve(_ raw: String, provider: String, aliases: [String: String] = [:]) -> String {
        guard !raw.isEmpty, raw != "未归属模型" else { return "未归属模型" }
        var value = aliases[provider + "|" + raw] ?? aliases["*|" + raw] ?? raw
        value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Provider-qualified IDs and display punctuation are deterministic aliases.
        if let last = value.split(separator: "/").last { value = String(last) }
        value = value.replacingOccurrences(of: #"-(20\d{6})$"#, with: "", options: .regularExpression)
        if let match = names[key(value)] { return match }
        if let match = knownAliases[value] { return match }
        if provider == "kimi", let match = ["k3": "kimi-k3", "k3-256k": "kimi-k3", "k3.1-pro": "kimi-k3.1-pro", "k3.1-pro-highspeed": "kimi-k3.1-pro-highspeed"][value] { return match }
        // Some gateways put the Claude version before the family (claude-5-fable).
        let reordered = value.replacingOccurrences(of: #"^claude-([0-9]+(?:[.-][0-9]+)?)-(opus|sonnet|haiku|fable)$"#, with: "claude-$2-$1", options: .regularExpression)
        if let match = names[key(reordered)] { return match }
        // Preserve unknown IDs, including -fast/-highspeed, instead of pricing a
        // distinct tier as its cheapest similarly named model.
        return aliases[provider + "|" + raw] ?? aliases["*|" + raw] ?? raw
    }
    static func configured(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String: String] {
        var result: [String: String] = [:]
        let claude = home.appendingPathComponent(".claude/settings.json")
        if let data = try? Data(contentsOf: claude), let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let env = value["env"] as? [String: Any] {
            for family in ["opus", "sonnet", "haiku", "fable"] {
                if let target = env["ANTHROPIC_DEFAULT_\(family.uppercased())_MODEL"] as? String { result["claude|" + family] = target }
            }
        }
        // Read just the model mapping in a known config file, never API keys.
        if let text = try? String(contentsOf: home.appendingPathComponent(".kimi-code/config.toml"), encoding: .utf8) {
            var alias: String?
            for line in text.components(separatedBy: .newlines) {
                let line = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") { alias = line.hasPrefix("[models.\"") && line.hasSuffix("\"]") ? String(line.dropFirst(9).dropLast(2)) : nil }
                if let alias, let match = line.range(of: #"^model\s*=\s*\"([^\"]+)\""#, options: .regularExpression) {
                    let parts = line[match].split(separator: "\""); if parts.count >= 2 { result["kimi|" + alias] = String(parts[1]) }
                }
            }
        }
        return result
    }
}
