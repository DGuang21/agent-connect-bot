import Foundation
import JavaScriptCore

@main struct PayloadTests {
    static func main() {
        let text = String(repeating: "跨设备对话 🚀 payload\n", count: 270_000), data = Data(text.utf8)
        let chunks = stride(from: 0, to: data.count, by: 102_400).map { data.subdata(in: $0..<min($0 + 102_400, data.count)).base64EncodedString() }
        let context = JSContext()!
        let decode: @convention(block) ([String], Int) -> String? = { CodexPayload.decode($0, size: $1) }
        context.setObject(decode, forKeyedSubscript: "decode" as NSString)
        let started = ProcessInfo.processInfo.systemUptime
        let actual = context.objectForKeyedSubscript("decode")!.call(withArguments: [chunks, data.count])!.toString()
        precondition(actual == text)
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        precondition(CodexPayload.decode(chunks, size: data.count - 1) == nil)
        precondition(CodexPayload.decode(["%%%"], size: 3) == nil)
        precondition(CodexPayload.decode([Data([0xff]).base64EncodedString()], size: 1) == nil)
        precondition(CodexPayload.decode(chunks, size: 65 * 1024 * 1024) == nil)
        print("Native JavaScriptCore payload bridge: \(data.count) bytes decoded in \(elapsed) ms; UTF-8, size and base64 validation passed")
    }
}
