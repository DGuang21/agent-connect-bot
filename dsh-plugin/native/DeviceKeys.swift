import CryptoKit
import Foundation
import Security

/// CryptoKit's opaque representation can only be restored by the Secure Enclave
/// that created it. Never export a raw private key or advertise a software key.
enum DeviceKeys {
    private typealias Key = SecureEnclave.P256.Signing.PrivateKey
    private static let algorithm = "ecdsa_p256_sha256"

    private static func item(_ id: String) throws -> PluginCredential {
        guard UUID(uuidString: id) != nil else { throw appError("设备密钥编号无效") }
        return PluginCredential(service: "device-keys", account: id)
    }

    private static func load(_ id: String) throws -> Key {
        guard let sealed = try item(id).read() else { throw appError("未找到设备密钥，请重新验证这台 Mac") }
        return try Key(dataRepresentation: sealed)
    }

    private static func info(_ id: String, _ key: Key) -> [String: String] {
        ["keyId": id, "algorithm": algorithm, "protectionClass": "hardware_secure_enclave",
         "publicKeySpkiDerBase64": key.publicKey.derRepresentation.base64EncodedString()]
    }

    static func create() throws -> [String: String] {
        guard SecureEnclave.isAvailable else { throw appError("Codex 远程验证需要带安全隔区的 Mac（Apple 芯片或 T2 芯片）") }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error)
        else { throw error?.takeRetainedValue() ?? appError("无法配置设备密钥") }
        let key = try Key(accessControl: access)
        let id = UUID().uuidString
        try item(id).save(key.dataRepresentation, insertOnly: true)
        return info(id, key)
    }

    static func get(_ id: String) throws -> [String: String] { try info(id, load(id)) }

    static func sign(_ id: String, _ base64: String) throws -> [String: String] {
        guard let bytes = Data(base64Encoded: base64), bytes.count <= 16384 else { throw appError("设备签名内容无效") }
        let signature = try load(id).signature(for: bytes)
        return ["algorithm": algorithm, "signatureDerBase64": signature.derRepresentation.base64EncodedString()]
    }

    static func delete(_ id: String) throws { try item(id).delete() }
}
