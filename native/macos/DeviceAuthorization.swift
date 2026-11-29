import Foundation
import Network
import AppKit

final class DeviceAuthorization {
    private var listener: NWListener?
    private var timeout: Timer?
    private var completion: ((Result<String, Error>) -> Void)?
    func start(_ input: String, state: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard self.completion == nil else { completion(.failure(appError("已有验证正在进行"))); return }
        guard let url = URL(string: input), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), url.host == "auth.openai.com", url.scheme == "https", url.path == "/oauth/authorize", parts.queryItems?.first(where: { $0.name == "state" })?.value == state, parts.queryItems?.first(where: { $0.name == "redirect_uri" })?.value == "http://localhost:1457/auth/callback" else { completion(.failure(appError("无效的验证地址"))); return }
        self.completion = completion
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 1457)
            let listener = try NWListener(using: parameters); self.listener = listener
            listener.stateUpdateHandler = { [weak self] status in
                switch status { case .ready: NSWorkspace.shared.open(url); case .failed: self?.finish(.failure(appError("验证端口正被占用，请关闭其他验证页面后重试"))); default: break }
            }
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                    guard let self, let data, let request = String(data: data, encoding: .utf8), let line = request.components(separatedBy: "\r\n").first else { connection.cancel(); return }
                    let fields = line.split(separator: " ")
                    guard fields.count > 1, fields[0] == "GET", let callback = URLComponents(string: "http://localhost:1457" + fields[1]), callback.path == "/auth/callback", callback.queryItems?.first(where: { $0.name == "state" })?.value == state else { connection.cancel(); return }
                    let message = "验证已完成，请返回 Agent Connect。"
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(message.utf8.count)\r\nConnection: close\r\n\r\n" + message
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    if callback.queryItems?.contains(where: { $0.name == "code" }) == true { self.finish(.success(callback.string!)) } else { self.finish(.failure(appError("验证已取消"))) }
                }
            }
            listener.start(queue: .main)
            timeout = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in self?.finish(.failure(appError("验证超时，请重试"))) }
        } catch { finish(.failure(error)) }
    }
    func cancel() { finish(.failure(appError("验证已取消"))) }
    private func finish(_ result: Result<String, Error>) { timeout?.invalidate(); listener?.cancel(); listener = nil; let callback = completion; completion = nil; callback?(result) }
}
