import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct AgentSkill: Codable, Identifiable, Equatable { let name: String; let description: String; let path: String?; var id: String { name + (path ?? "") } }
struct AgentOption: Codable, Identifiable, Equatable {
    let id: String; let name: String
    /// Models only: the provider they come from and the reasoning levels the host advertises.
    var group: String? = nil; var efforts: [String]? = nil; var defaultEffort: String? = nil; var thinking: String? = nil
    /// Permissions only: the host's one-line explanation.
    var detail: String? = nil
    init(id: String, name: String) { self.id = id; self.name = name }
}
extension Array where Element == AgentOption {
    /// Models grouped by provider in the host's order, for sectioned menus.
    var byGroup: [(group: String, models: [AgentOption])] {
        var order: [String] = [], map: [String: [AgentOption]] = [:]
        for option in self { let key = option.group ?? ""; if map[key] == nil { order.append(key) }; map[key, default: []].append(option) }
        return order.map { ($0, map[$0] ?? []) }
    }
}
/// Reasoning levels as Kimi Code shows them: "xhigh" → "Xhigh".
func effortLabel(_ effort: String) -> String { ["off": "关闭思考", "on": "开启思考"][effort] ?? effort.prefix(1).uppercased() + effort.dropFirst() }
/// Provider ids as section titles: `managed:kimi-code` → `Kimi Code`.
func modelGroupTitle(_ group: String) -> String {
    let id = group.hasPrefix("managed:") ? String(group.dropFirst(8)) : group
    return ["kimi-code": "Kimi Code", "openai": "OpenAI", "anthropic": "Anthropic"][id] ?? id
}
struct AgentCapabilities: Codable, Equatable {
    var permissions: [AgentOption]?; var images = false; var files = false; var skills: [AgentSkill] = []; var modes: [AgentOption] = []; var models: [AgentOption] = []; var goal = false; var plan = false; var review: Bool?; var steer: Bool?; var rollback: Bool?; var workspaceDiff: Bool?; var note: String?; var readOnly: String?
}
struct LocalAgent: Codable, Identifiable {
    let id: String; let path: String; let installed: Bool; let enabled: Bool
    var fullAccess: Bool = true; var extraArgs: [String] = []; var environment: [String: String] = [:]
    var protocolArgs: [String] = []; var accessArgs: [String] = []
    enum CodingKeys: String, CodingKey { case id, path, installed, enabled, fullAccess, extraArgs, environment, protocolArgs, accessArgs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); path = try c.decode(String.self, forKey: .path)
        installed = try c.decode(Bool.self, forKey: .installed); enabled = try c.decode(Bool.self, forKey: .enabled)
        fullAccess = try c.decodeIfPresent(Bool.self, forKey: .fullAccess) ?? true
        extraArgs = try c.decodeIfPresent([String].self, forKey: .extraArgs) ?? []
        environment = try c.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
        protocolArgs = try c.decodeIfPresent([String].self, forKey: .protocolArgs) ?? []
        accessArgs = try c.decodeIfPresent([String].self, forKey: .accessArgs) ?? []
    }
    var argsText: String { extraArgs.map(Self.quoted).joined(separator: " ") }
    var environmentText: String { environment.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }.joined(separator: "\n") }
    func preview(args: String) -> String { ([path.isEmpty ? id : path] + protocolArgs + (fullAccess ? accessArgs : [])).map(Self.quoted).joined(separator: " ") + (args.isEmpty ? "" : " " + args) }
    static func quoted(_ value: String) -> String { value.isEmpty || value.rangeOfCharacter(from: CharacterSet(charactersIn: " \t\"'\\$`")) != nil ? "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" : value }
}
struct DraftAttachment: Identifiable { let id = UUID().uuidString; let name: String; let mime: String; let bytes: Data; let text: String?
    var payload: [String: Any] { var p: [String: Any] = ["id": id, "name": name, "mime": mime, "size": bytes.count]; if let text { p["text"] = text } else { p["data"] = bytes.base64EncodedString() }; return p }
}
struct PlanStep: Identifiable, Equatable { let id: Int; let text: String; let status: String }
struct ComposerOptions { var attachments: [DraftAttachment] = []; var skill = ""; var mode = ""; var permission = ""; var model = ""; var effort = ""; var plan = false; var goal = "" }

extension AppModel {
    func descriptionFor(_ id: String) -> String { (preferences["descriptions"] as? [String: String])?[id] ?? "" }
    func saveDescription(_ id: String, _ text: String) { action("saveSettings", ["deviceId": id, "description": text]) }
    func saveLocal(_ id: String, enabled: Bool, path: String) { action("saveSettings", ["localAgent": ["id": id, "enabled": enabled, "path": path]]) }
    /// Returns the host's validation message, shown beside the launch fields.
    func saveLocalLaunch(_ agent: LocalAgent, path: String, fullAccess: Bool, args: String, environment: String) async -> String? {
        do { _ = try await host.call("saveSettings", ["localAgent": ["id": agent.id, "enabled": agent.enabled, "path": path, "fullAccess": fullAccess, "extraArgs": args, "environment": environment]]); return nil }
        catch { return error.localizedDescription }
    }
    func saveAI(enabled: Bool, tasks: Bool) { action("saveSettings", ["aiAccess": ["enabled": enabled, "allowTasks": tasks]]) }
    var aiEnabled: Bool { aiAccess["enabled"] as? Bool ?? false }
    var aiTasks: Bool { aiAccess["allowTasks"] as? Bool ?? false }
    var brandIDs: [String] { (directAI.profiles.isEmpty && directAI.chats.isEmpty ? [] : ["assistant"]) + ["codex", "kimi", "claude", "qoder", "qoder-web", "deepseek"].filter { id in devices.contains { $0.admitted && Self.brand($0.provider) == id } || ["codex", "kimi"].contains(id) } }
    nonisolated static func brand(_ provider: String) -> String { provider.replacingOccurrences(of: "-local", with: "") }
    func addAttachments() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false; panel.prompt = "添加附件"
        panel.message = "支持图片和 UTF-8 文本文件；每个文件最多 8 MB。"
        if !capabilities.files { panel.allowedContentTypes = [.png, .jpeg, .gif, .webP] }
        guard panel.runModal() == .OK else { return }
        do {
            var additions: [DraftAttachment] = []
            for url in panel.urls {
                let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
                guard size <= 8 * 1024 * 1024 else { throw appError("\(url.lastPathComponent) 超过 8 MB") }
                let bytes = try Data(contentsOf: url), type = UTType(filenameExtension: url.pathExtension), isImage = type?.conforms(to: .image) == true
                if isImage {
                    guard capabilities.images, ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(type?.preferredMIMEType ?? "") else { throw appError("请使用 PNG、JPEG、GIF 或 WebP 图片") }
                    additions.append(DraftAttachment(name: url.lastPathComponent, mime: type!.preferredMIMEType!, bytes: bytes, text: nil))
                } else {
                    guard capabilities.files, let text = String(data: bytes, encoding: .utf8), !text.contains("\0") else { throw appError("当前连接支持 UTF-8 文本附件；这个文件暂不支持") }
                    additions.append(DraftAttachment(name: url.lastPathComponent, mime: type?.preferredMIMEType ?? "text/plain", bytes: bytes, text: text))
                }
            }
            guard (composer.attachments + additions).reduce(0, { $0 + $1.bytes.count }) <= 12 * 1024 * 1024 else { throw appError("单条消息的附件总量不能超过 12 MB") }
            composer.attachments += additions
        } catch { self.error = error.localizedDescription }
    }
}
