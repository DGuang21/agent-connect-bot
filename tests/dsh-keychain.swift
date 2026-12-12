import CryptoKit
import Foundation

func appError(_ message: String) -> NSError {
    NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

@main struct KeychainProbe {
    static func check(_ ok: Bool) throws {
        guard ok else { throw appError("DSH keychain check failed") }
    }

    static func main() throws {
        if CommandLine.arguments.count == 3 {
            let account = CommandLine.arguments[1], id = CommandLine.arguments[2]
            let saved = try AccountStore.load(account) as? [String: String]
            try check(saved == ["fixture": "updated"])
            if !id.isEmpty {
                let msg = Data("DSH test challenge".utf8)
                let identity = try DeviceKeys.get(id)
                let proof = try DeviceKeys.sign(id, msg.base64EncodedString())
                try check(identity["protectionClass"] == "hardware_secure_enclave")
                try check(identity["algorithm"] == "ecdsa_p256_sha256" && proof["algorithm"] == identity["algorithm"])
                let key = try P256.Signing.PublicKey(derRepresentation: Data(base64Encoded: identity["publicKeySpkiDerBase64"]!)!)
                let signature = try P256.Signing.ECDSASignature(derRepresentation: Data(base64Encoded: proof["signatureDerBase64"]!)!)
                try check(key.isValidSignature(signature, for: msg))
                try check((try? DeviceKeys.sign(id, Data(count: 16385).base64EncodedString())) == nil)
                print("Secure Enclave verified")
            }
            return
        }

        // Only touch a random synthetic profile and a freshly generated key.
        let account = "codex-dsh-" + UUID().uuidString
        try check(try AccountStore.load(account) is NSNull)
        try check((try? AccountStore.load("codex-dsh-invalid")) == nil)
        try AccountStore.save(account, ["fixture": String(repeating: "X", count: 16384)])
        defer { try? AccountStore.save(account, NSNull()) }
        try check((try AccountStore.load(account) as? [String: String])?["fixture"]?.count == 16384)
        try AccountStore.save(account, ["fixture": "updated"])
        let id = SecureEnclave.isAvailable ? try DeviceKeys.create()["keyId"]! : ""
        defer { if !id.isEmpty { try? DeviceKeys.delete(id) } }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = [account, id]
        try child.run()
        child.waitUntilExit()
        try check(child.terminationStatus == 0)
        if !id.isEmpty {
            try DeviceKeys.delete(id)
            try check((try? DeviceKeys.get(id)) == nil)
        }
        try AccountStore.save(account, NSNull())
        try check(try AccountStore.load(account) is NSNull)
        print("Keychain verified")
    }
}
