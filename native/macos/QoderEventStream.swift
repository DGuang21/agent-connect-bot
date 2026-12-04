import Foundation

// AsyncBytes.lines skips empty lines, which are the event boundaries in SSE.
func forwardQoderEventLines(_ bytes: URLSession.AsyncBytes, onChunk: @MainActor (String) -> Void) async throws {
    var line: [UInt8] = []
    var previousWasCR = false
    var firstLine = true
    for try await byte in bytes {
        let followsCR = previousWasCR
        previousWasCR = byte == 0x0D
        if followsCR && byte == 0x0A { continue }
        if byte != 0x0A && byte != 0x0D {
            line.append(byte)
            continue
        }
        try Task.checkCancellation()
        line.append(0x0A)
        let content = firstLine && line.starts(with: [0xEF, 0xBB, 0xBF]) ? line.dropFirst(3) : line[...]
        await onChunk(String(decoding: content, as: UTF8.self))
        line.removeAll(keepingCapacity: true)
        firstLine = false
    }
}
