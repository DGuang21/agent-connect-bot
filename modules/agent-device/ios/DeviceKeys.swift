import Foundation
import Security

enum DeviceKeyError: Error, LocalizedError {
  case failed(String)
  var errorDescription: String? { if case .failed(let text) = self { return text }; return nil }
}

public final class DeviceKeys {
  private static let prefix = "com.daguang.agentconnect.device."
  private static func tag(_ id: String) throws -> Data {
    guard UUID(uuidString: id) != nil else { throw DeviceKeyError.failed("Invalid device key id") }
    return Data((prefix + id).utf8)
  }
  private static func query(_ id: String) throws -> [String: Any] {
    [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: try tag(id),
     kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
     kSecAttrKeyClass as String: kSecAttrKeyClassPrivate, kSecUseDataProtectionKeychain as String: true]
  }
  private static func load(_ id: String) throws -> SecKey {
    var q = try query(id); q[kSecReturnRef as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    guard status == errSecSuccess, let result else { throw DeviceKeyError.failed("Device key unavailable (\(status))") }
    return result as! SecKey
  }
  public static func create() throws -> [String: String] {
    let id = UUID().uuidString
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error) else { throw DeviceKeyError.failed("Cannot configure device key access") }
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256,
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave, kSecUseDataProtectionKeychain as String: true,
      kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true, kSecAttrApplicationTag as String: try tag(id), kSecAttrAccessControl as String: access]
    ]
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
      throw DeviceKeyError.failed("Secure Enclave key creation failed: \(error?.takeRetainedValue().localizedDescription ?? "unknown")")
    }
    do { return try info(id, key) } catch { try? delete(id); throw error }
  }
  private static func info(_ id: String, _ key: SecKey) throws -> [String: String] {
    var error: Unmanaged<CFError>?
    guard let publicKey = SecKeyCopyPublicKey(key), let x963 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else { throw DeviceKeyError.failed("Cannot read device public key") }
    // ASN.1 SubjectPublicKeyInfo for id-ecPublicKey / prime256v1 + uncompressed point.
    let prefix: [UInt8] = [0x30,0x59,0x30,0x13,0x06,0x07,0x2a,0x86,0x48,0xce,0x3d,0x02,0x01,0x06,0x08,0x2a,0x86,0x48,0xce,0x3d,0x03,0x01,0x07,0x03,0x42,0x00]
    guard x963.count == 65 else { throw DeviceKeyError.failed("Unexpected P-256 public key") }
    let attributes = SecKeyCopyAttributes(key) as? [String: Any]
    guard (attributes?[kSecAttrTokenID as String] as? String) == (kSecAttrTokenIDSecureEnclave as String) else { throw DeviceKeyError.failed("Device key is not Secure Enclave protected") }
    return ["keyId": id, "algorithm": "ecdsa_p256_sha256", "protectionClass": "hardware_secure_enclave", "publicKeySpkiDerBase64": (Data(prefix) + x963).base64EncodedString()]
  }
  public static func get(_ id: String) throws -> [String: String] { try info(id, load(id)) }
  public static func sign(_ id: String, _ base64: String) throws -> [String: String] {
    guard let bytes = Data(base64Encoded: base64), bytes.count <= 16384 else { throw DeviceKeyError.failed("Invalid signing payload") }
    let key = try load(id); var error: Unmanaged<CFError>?
    guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, bytes as CFData, &error) as Data? else { throw DeviceKeyError.failed("Device signature failed") }
    return ["algorithm": "ecdsa_p256_sha256", "signatureDerBase64": signature.base64EncodedString()]
  }
  public static func delete(_ id: String) throws {
    let status = SecItemDelete(try query(id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw DeviceKeyError.failed("Device key deletion failed (\(status))") }
  }
}
