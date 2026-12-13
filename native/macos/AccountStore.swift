import Foundation
#if DSH_PLUGIN
private typealias CredentialItem = PluginCredential
#else
import Security

/// The separately signed standalone app keeps its data-protection keychain.
private struct CredentialItem {
    private let query: [String: Any]

    init(service: String, account: String) {
        let prefix = "com.daguang.agentconnect."
        query = [kSecClass as String: kSecClassGenericPassword,
                 kSecAttrService as String: prefix + service,
                 kSecAttrAccount as String: account,
                 kSecUseDataProtectionKeychain as String: true]
    }

    func read() throws -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw appError("无法读取钥匙串（\(status)）") }
        return data
    }

    func insert(_ data: Data) throws {
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw appError("无法写入钥匙串（\(status)）") }
    }

    func save(_ data: Data) throws {
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound { try insert(data) }
        else if status != errSecSuccess { throw appError("无法更新钥匙串（\(status)）") }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw appError("无法删除钥匙串条目（\(status)）") }
    }
}

#endif

enum AccountStore {
    private static func item(_ provider: String) throws -> CredentialItem {
        let codexProfile = provider.hasPrefix("codex-dsh-") && UUID(uuidString: String(provider.dropFirst("codex-dsh-".count))) != nil
        guard codexProfile || ["kimi", "codex", "codex-dsh-index", "ai-access", "ai-models", "relay", "dsh-remote", "qoder-web"].contains(provider) else { throw appError("未知 Agent") }
        return CredentialItem(service: "accounts", account: provider)
    }

    static func load(_ provider: String) throws -> Any {
        guard let data = try item(provider).read() else { return NSNull() }
        return try JSONSerialization.jsonObject(with: data)
    }

    static func save(_ provider: String, _ value: Any) throws {
        let entry = try item(provider)
        if value is NSNull { try entry.delete() }
        else { try entry.save(JSONSerialization.data(withJSONObject: value)) }
    }
}
