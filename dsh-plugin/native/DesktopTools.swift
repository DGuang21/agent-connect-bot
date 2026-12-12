import AppKit
import CoreImage.CIFilterBuiltins

@MainActor final class DesktopTools {
    let host: ProtocolHost
    let stats: TokenStatistics
    var phone: [String: Any] = [:]
    private var requests: [String: (String, [String: Any], CheckedContinuation<Bool, Never>)] = [:]
    init(host: ProtocolHost, stats: TokenStatistics) { self.host = host; self.stats = stats }

    private lazy var ai: DirectAIStore = {
        let store = DirectAIStore()
        store.usageRecorded = { [weak self] row in self?.stats.ingest([row]) }
        store.invoke = { [weak self] name, args in
            guard let self, DirectAIStore.toolNames.contains(name),
                  let source = args["_sourceConversation"] as? String else { throw appError("无效调度") }
            if name == "create_task" {
                let token = UUID().uuidString
                let approved = await withCheckedContinuation { continuation in
                    self.requests[source] = (token, args, continuation)
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(300))
                        self?.answer(source, token, false)
                    }
                }
                guard approved else { throw appError("未批准，未派发任务") }
                try Task.checkCancellation()
            }
            return try await self.host.call("dispatchTool", ["name": name, "arguments": args, "source": source])
        }
        return store
    }()

    private func answer(_ id: String, _ token: String, _ approve: Bool) {
        guard let pending = requests[id], pending.0 == token else { return }
        requests.removeValue(forKey: id)
        pending.2.resume(returning: approve)
    }

    // Saved API keys never go to the browser, including when listing profiles.
    func request(_ p: [String: Any]) throws -> [String: Any] {
        func field(_ key: String) -> String { p[key] as? String ?? "" }
        var id = field("chat")
        switch field("op") {
        case "profile":
            var profile = DirectAIProfile()
            profile.name = field("name"); profile.apiKey = field("secret")
            profile.baseURL = field("url"); profile.model = field("model")
            try ai.saveProfile(profile)
        case "remove": try ai.deleteProfile(field("profile"))
        case "send":
            guard !field("text").isEmpty, field("text").count <= 200000, !ai.running.contains(id) else { throw appError("请检查输入，或等待上一轮结束") }
            if id.isEmpty { id = try ai.create(profileID: field("profile"), project: "") }
            guard ai.chat(id) != nil else { throw appError("找不到 AI 对话") }
            ai.send(field("text"), to: id, allowTools: p["allowTools"] as? Bool == true)
        case "approve", "decline":
            guard requests[id]?.0 == field("token") else { throw appError("此确认已失效") }
            answer(id, field("token"), field("op") == "approve")
        case "stop":
            ai.stop(id)
            if let token = requests[id]?.0 { answer(id, token, false) }
        case "delete": _ = try ai.manage(id, action: "delete", value: ""); id = ""
        case "list": break
        default: throw appError("未知 AI 操作")
        }
        let chat = ai.chat(id)
        var result: [String: Any] = [
          "profiles": ai.profiles.map { ["id": $0.id, "name": $0.name, "model": $0.model, "url": $0.baseURL] },
          "chats": ai.chats.map { ["id": $0.id, "title": $0.title] },
          "id": id, "running": ai.running.contains(id), "error": chat?.error ?? ai.notice ?? "",
          "items": (chat?.items ?? []).map { ["id": $0.id, "role": $0.role, "text": $0.text, "name": $0.name ?? ""] }
        ]
        if let pending = requests[id] { result["approval"] = ["token": pending.0, "task": pending.1] as [String: Any] }
        return result
    }

    func phoneInfo() -> [String: Any] {
        var state = phone
        if let link = state.removeValue(forKey: "qr") as? String, !link.isEmpty {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(link.utf8)
            if let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
               let png = CIContext().pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) {
                state["image"] = png.base64EncodedString()
            }
        }
        return state
    }

    nonisolated static func usage(_ records: [TokenRecord], _ period: TokenPeriod, _ aliases: [String: String]) -> [String: Any] {
        let t = TokenSummary.make(records, period: period, aliases: aliases)
        func group(_ items: [TokenBreakdown]) -> [[String: Any]] {
            items.map { ["name": $0.name, "total": $0.total, "input": $0.input, "output": $0.output,
                         "estimate": $0.pricedTokens > 0 ? $0.pricing.amount : ""] }
        }
        let raw = Set(records.filter { !$0.model.isEmpty }.map { $0.provider + "|" + $0.model })
        return ["total": t.total, "input": t.input, "output": t.output, "cached": t.cached,
                "agents": group(t.agents), "models": group(t.models), "channels": group(t.channels),
                "estimate": t.pricedTokens > 0 ? t.pricing.amount : "", "priced": t.pricedTokens,
                "days": t.days.map { ["date": $0.date.timeIntervalSince1970, "total": $0.total] },
                "mappings": raw.sorted().map { ["key": $0, "value": aliases[$0] ?? ""] }]
    }
}
