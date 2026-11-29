import Foundation

// Keep the configured key in native memory. Only the official balance response crosses into JS.
private final class BalanceSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
enum DeepSeekBalance {
    static func key(from text: String) -> String? {
        var inRefs = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "refs:" { inRefs = true; continue }
            if inRefs && !raw.hasPrefix(" ") && !line.isEmpty && !line.hasPrefix("#") { inRefs = false }
            guard inRefs, line.hasPrefix("DEEPSEEK_API_KEY:") else { continue }
            var value = String(line.dropFirst("DEEPSEEK_API_KEY:".count)).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") { value = (try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed)) as? String ?? "" }
            else if value.hasPrefix("'") && value.hasSuffix("'") { value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
            else if let at = value.range(of: " #") { value = String(value[..<at.lowerBound]) }
            return valid(value) ? value : nil
        }
        return nil
    }
    private static func valid(_ key: String) -> Bool { key.range(of: #"^sk-[A-Za-z0-9_-]{8,200}$"#, options: .regularExpression) != nil }
    static func read() async throws -> [String: Any] {
        let env = ProcessInfo.processInfo.environment
        let home = env["DSH_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh")
        let token = env["DEEPSEEK_API_KEY"].flatMap { valid($0) ? $0 : nil } ?? (try? String(contentsOf: home.appendingPathComponent(".credentials.yaml"), encoding: .utf8)).flatMap { key(from: $0) }
        guard let token else { throw appError("本机 DSH 未提供可读取的 DeepSeek 官方 API 凭据") }
        var request = URLRequest(url: URL(string: "https://api.deepseek.com/user/balance")!); request.timeoutInterval = 20
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral, delegate: BalanceSessionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, data.count < 65536 else { throw appError("DeepSeek 官方余额暂不可用（HTTP \(status)）") }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any], let balances = result["balance_infos"] as? [[String: Any]] else { throw appError("DeepSeek 余额响应格式不支持") }
        return ["is_available": result["is_available"] as? Bool ?? false, "balance_infos": balances.map { ["currency": $0["currency"] as? String ?? "", "total_balance": $0["total_balance"] as? String ?? ""] }]
    }
}
