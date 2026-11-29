import ExpoModulesCore
import AuthenticationServices
import Network
import UIKit

public class AgentDeviceModule: Module {
  private var authorization: DeviceAuthorization?
  public func definition() -> ModuleDefinition {
    Name("AgentDevice")
    AsyncFunction("createKey") { try DeviceKeys.create() }
    AsyncFunction("getKey") { (id: String) in try DeviceKeys.get(id) }
    AsyncFunction("sign") { (id: String, payload: String) in try DeviceKeys.sign(id, payload) }
    AsyncFunction("deleteKey") { (id: String) in try DeviceKeys.delete(id) }
    AsyncFunction("authorize") { (url: String, state: String, promise: Promise) in
      guard self.authorization == nil else { promise.reject("AUTH_BUSY", "An authorization is already open"); return }
      let authorization = DeviceAuthorization()
      self.authorization = authorization
      authorization.begin(url, state: state) { result in
        self.authorization = nil
        switch result { case .success(let value): promise.resolve(value); case .failure(let error): promise.reject("AUTH_FAILED", error.localizedDescription) }
      }
    }.runOnQueue(.main)
    AsyncFunction("cancelAuthorization") { self.authorization?.cancel() }.runOnQueue(.main)
  }
}

private final class DeviceAuthorization: NSObject, ASWebAuthenticationPresentationContextProviding {
  private var listener: NWListener?
  private var session: ASWebAuthenticationSession?
  private var completion: ((Result<String, Error>) -> Void)?
  private var timer: DispatchWorkItem?
  private var state = ""
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
  }
  func begin(_ urlString: String, state: String, completion: @escaping (Result<String, Error>) -> Void) {
    self.completion = completion; self.state = state
    guard let url = URL(string: urlString), url.scheme == "https", url.host == "auth.openai.com", url.path == "/oauth/authorize" else { finish(.failure(DeviceKeyError.failed("Invalid authorization URL"))); return }
    do {
      let parameters = NWParameters.tcp
      parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 1457)
      let listener = try NWListener(using: parameters)
      self.listener = listener
      listener.newConnectionHandler = { [weak self] connection in
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
          guard let self else { connection.cancel(); return }
          let line = String(data: data ?? Data(), encoding: .utf8)?.components(separatedBy: "\r\n").first ?? ""
          let parts = line.split(separator: " ")
          guard parts.count >= 2, parts[0] == "GET", let components = URLComponents(string: "http://localhost:1457" + parts[1]), components.path == "/auth/callback", components.queryItems?.first(where: { $0.name == "state" })?.value == self.state else {
            connection.send(content: Data("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() }); return
          }
          let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 10\r\nConnection: close\r\n\r\nAuthorized"
          connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel(); self.finish(.success(components.string!))
          })
        }
      }
      listener.stateUpdateHandler = { [weak self] status in
        guard let self else { return }
        if case .failed(let error) = status { self.finish(.failure(error)) }
        if case .ready = status {
          self.session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, error in
            guard let self, self.completion != nil else { return }
            self.finish(.failure(error ?? DeviceKeyError.failed("Authorization cancelled")))
          }
          self.session?.presentationContextProvider = self
          guard self.session?.start() == true else { self.finish(.failure(DeviceKeyError.failed("Cannot open authorization"))); return }
        }
      }
      listener.start(queue: .main)
      let timeout = DispatchWorkItem { [weak self] in self?.finish(.failure(DeviceKeyError.failed("Authorization expired"))) }
      self.timer = timeout; DispatchQueue.main.asyncAfter(deadline: .now() + 600, execute: timeout)
    } catch { finish(.failure(error)) }
  }
  func cancel() { finish(.failure(DeviceKeyError.failed("Authorization cancelled"))) }
  private func finish(_ result: Result<String, Error>) {
    guard let callback = completion else { return }
    completion = nil; timer?.cancel(); listener?.cancel(); session?.cancel(); session = nil
    callback(result)
  }
}
