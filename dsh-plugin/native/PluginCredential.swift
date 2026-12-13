import CryptoKit
import Darwin
import Foundation

/// Local to Agent Connect, independent of Worker signing identity. The file
/// key prevents disclosure of individual records in isolation. A process
/// with access to the whole directory as the same user can also read the key.
struct PluginCredential {
    private static let root = ClientPreferences.directory.appendingPathComponent("credentials-v1", isDirectory: true)
    private static let keyFile = root.appendingPathComponent("master.key")
    private static let invalid = appError("无法验证本机凭据，请检查 Agent Connect DSH 的凭据目录和权限")
    private let binding: Data
    private let url: URL

    init(service: String, account: String) {
        binding = Data((service + "\0" + account).utf8)
        let name = SHA256.hash(data: binding).map { String(format: "%02x", $0) }.joined()
        url = Self.root.appendingPathComponent(name + ".sealed")
    }

    // Serialize first use, rotation of refresh tokens and deletes across Workers.
    private static func locked<T>(_ action: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw invalid }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              flock(fd, LOCK_EX) == 0 else { throw invalid }
        return try action()
    }

    private static func bytes(_ path: URL) throws -> Data? {
        let fd = open(path.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw invalid }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw invalid }
        return try file.readToEnd() ?? Data()
    }

    private static func replace(_ path: URL, with data: Data) throws {
        let tmp = root.appendingPathComponent(UUID().uuidString + ".tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw invalid }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { unlink(tmp.path) }
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        guard rename(tmp.path, path.path) == 0 else { throw invalid }
    }

    private static func key(create: Bool) throws -> SymmetricKey {
        if let data = try bytes(keyFile) {
            guard data.count == 32 else { throw invalid }
            return SymmetricKey(data: data)
        }
        // Never generate a replacement over an existing store with a lost key.
        guard create, try !FileManager.default.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasSuffix(".sealed") })
        else { throw invalid }
        let key = SymmetricKey(size: .bits256)
        try replace(keyFile, with: key.withUnsafeBytes { Data($0) })
        return key
    }

    private func decrypt(_ data: Data, _ key: SymmetricKey) throws -> Data {
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: binding) }
        catch { throw Self.invalid }
    }

    func read() throws -> Data? {
        try Self.locked {
            guard let data = try Self.bytes(url) else { return nil }
            return try decrypt(data, Self.key(create: false))
        }
    }

    func save(_ data: Data, insertOnly: Bool = false) throws {
        try Self.locked {
            let existing = try Self.bytes(url)
            guard !insertOnly || existing == nil else { throw Self.invalid }
            let key = try Self.key(create: existing == nil)
            if let existing { _ = try decrypt(existing, key) }
            let sealed = try AES.GCM.seal(data, using: key, authenticating: binding)
            guard let combined = sealed.combined else { throw Self.invalid }
            try Self.replace(url, with: combined)
        }
    }

    func delete() throws {
        try Self.locked {
            if unlink(url.path) != 0 && errno != ENOENT { throw Self.invalid }
        }
    }
}
