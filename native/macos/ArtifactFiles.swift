import Foundation
import UniformTypeIdentifiers

enum ArtifactFiles {
    static let limit = 8 * 1024 * 1024
    static func local(path: String, cwd: String) throws -> [String: Any] {
        let root = URL(fileURLWithPath: cwd).standardizedFileURL.resolvingSymlinksInPath()
        let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard root.path != "/", file.path.hasPrefix(root.path + "/") else { throw appError("工件链接指向工作目录之外") }
        let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true, let size = properties.fileSize, size <= limit else { throw appError("仅支持预览 8 MB 以内的普通文件") }
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw appError("工件超过 8 MB 预览上限") }
        return ["dataBase64": data.base64EncodedString(), "mime": UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"]
    }
}

extension ArtifactFiles {
    /// ACP fs/read_text_file: UTF-8 text inside the session cwd, optional 1-based line window.
    static func readText(path: String, cwd: String, line: Int?, limit lines: Int?) throws -> String {
        let root = URL(fileURLWithPath: cwd).standardizedFileURL.resolvingSymlinksInPath()
        let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard path.hasPrefix("/"), root.path != "/", file.path.hasPrefix(root.path + "/") else { throw appError("只能读取会话项目目录内的文件") }
        let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true, (properties.fileSize ?? 0) <= 4 * 1024 * 1024 else { throw appError("只能读取 4 MB 以内的文本文件") }
        guard let text = String(data: try Data(contentsOf: file), encoding: .utf8) else { throw appError("文件不是 UTF-8 文本") }
        guard line != nil || lines != nil else { return text }
        let all = text.components(separatedBy: "\n"), start = max(0, (line ?? 1) - 1)
        guard start < all.count else { return "" }
        return all[start..<min(all.count, start + max(1, lines ?? all.count))].joined(separator: "\n")
    }
}

// Bounded streaming download. Never follows redirects carrying the device's credential.
final class ArtifactDownload: NSObject, URLSessionDataDelegate {
    private var data = Data()
    private var response: HTTPURLResponse?
    private var session: URLSession?
    private var completion: ((Result<[String: Any], Error>) -> Void)?
    func start(_ request: URLRequest, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        self.completion = completion
        let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil); self.session = session; session.dataTask(with: request).resume()
    }
    private func finish(_ value: Result<[String: Any], Error>) { let callback = completion; completion = nil; session?.invalidateAndCancel(); session = nil; callback?(value) }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        self.response = response as? HTTPURLResponse
        if response.expectedContentLength > ArtifactFiles.limit { completionHandler(.cancel); finish(.failure(appError("工件超过 8 MB 预览上限"))) } else { completionHandler(.allow) }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard completion != nil else { return }
        guard self.data.count + data.count <= ArtifactFiles.limit else { finish(.failure(appError("工件超过 8 MB 预览上限"))); return }
        self.data.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)); return }
        var value: [String: Any] = ["status": response?.statusCode ?? 0, "dataBase64": data.base64EncodedString(), "mime": response?.mimeType ?? "application/octet-stream"]
        if response?.statusCode != 200, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let message = body["msg"] as? String ?? body["message"] as? String { value["errorMessage"] = String(message.prefix(300)) }
        finish(.success(value))
    }
}
