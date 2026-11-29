import Foundation

enum CodexPayload {
    /// Avoid base64 and UTF-8 byte loops in the non-JIT JavaScriptCore host.
    static func decode(_ chunks: [String], size: Int) -> String? {
        guard size > 0, size <= 64 * 1024 * 1024, !chunks.isEmpty, chunks.count <= 4096 else { return nil }
        var data = Data(); data.reserveCapacity(size)
        for chunk in chunks {
            guard let part = Data(base64Encoded: chunk), data.count + part.count <= size else { return nil }
            data.append(part)
        }
        guard data.count == size else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
