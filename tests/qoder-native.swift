import Foundation
import JavaScriptCore

@main struct QoderNativeTest {
    @MainActor static func main() async throws {
        let context = JSContext()!
        let url = URL(string: CommandLine.arguments[2])!
        // The server keeps the stream open until the parser delivers the first event.
        let received: @convention(block) () -> Void = {
            let ack = url.deletingLastPathComponent().appendingPathComponent("received-first-event")
            URLSession.shared.dataTask(with: ack).resume()
        }
        context.setObject(received, forKeyedSubscript: "receivedFirstEvent" as NSString)
        context.exceptionHandler = { _, error in fatalError(error?.toString() ?? "JavaScript exception") }
        context.evaluateScript(try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8))
        context.evaluateScript("""
            const paths = [], events = [], carry = { buffer: '' };
            function receive(chunk) {
                const frames = Qoder.parseSSE(chunk, carry);
                if (!events.length && frames.length) receivedFirstEvent();
                events.push(...frames);
            }
            const client = new Qoder.QoderClient({
                async request(_, path) {
                    paths.push(path);
                    return { status: 200, text: JSON.stringify({ has_more: true, data: [
                        { session_id: 'a', environment_id: 'Mac & 工作' },
                        { session_id: 'b', environment_id: 'other' }
                    ] }) };
                }
            });
            client.sessions('Mac & 工作').then(page => client.sessions('', page.next_page_token));
            """)
        let (bytes, _) = try await URLSession.shared.bytes(from: url)
        let receive = context.objectForKeyedSubscript("receive")!
        try await forwardQoderEventLines(bytes) { _ = receive.call(withArguments: [$0]) }
        print(context.evaluateScript("JSON.stringify({ events, paths })")!.toString()!)
    }
}
