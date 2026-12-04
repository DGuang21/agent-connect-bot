import SwiftUI

// Stop, steer, review and rollback actions used by the composer and changes panel.
extension AppModel {
    var canSteer: Bool { running && capabilities.steer == true && connection == "已连接" && !sending && (!currentExcerpts.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    /// Adds an instruction to the running turn. Never retried automatically.
    func steer() {
        let submitted = draft, excerpts = currentExcerpts
        let text = ChatExcerpt.prompt(submitted, excerpts: excerpts)
        guard let key = selectedID, canSteer else { return }
        sending = true; error = nil
        Task {
            defer { sending = false }
            do { _ = try await host.call("steer", ["key": key, "text": text, "messageId": UUID().uuidString]); finishSubmittedDraft(key, text: submitted, excerpts: excerpts) }
            catch { self.error = error.localizedDescription }
        }
    }
    /// Interrupts the running turn once; the Agent reports the final state.
    func stop() {
        guard let key = selectedID, running, !stopping else { return }
        stopping = true; error = nil
        Task {
            defer { stopping = false }
            do { _ = try await host.call("stop", ["key": key]) } catch { self.error = "停止失败：" + error.localizedDescription }
        }
    }
    func startReview(_ target: [String: Any], detached: Bool) {
        guard let key = selectedID, !running else { return }
        sending = true; error = nil
        Task {
            defer { sending = false }
            do {
                let result = try await host.call("review", ["key": key, "target": target, "detached": detached]) as? [String: Any]
                if detached, let thread = result?["reviewThreadId"] as? String, thread != selected?.remoteId { managementNotice = "审查已在新的对话中开始，刷新列表后可以打开。"; refresh() }
            } catch { self.error = error.localizedDescription }
        }
    }
    /// Drops the last turns from history only; files the agent changed stay as they are.
    func rollback(turns: Int) {
        guard let key = selectedID, !running else { return }
        Task { do { _ = try await host.call("rollback", ["key": key, "turns": turns]); managementNotice = "已回退 \(turns) 轮对话。文件改动未撤销，请在「改动」中确认。" } catch { self.error = error.localizedDescription } }
    }
}

struct ReviewLauncher: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) private var dismiss
    @State private var target = "uncommittedChanges"
    @State private var branch = "main"
    @State private var sha = ""
    @State private var instructions = ""
    @State private var detached = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("代码审查").font(.headline)
            Picker("审查范围", selection: $target) {
                Text("未提交的改动").tag("uncommittedChanges")
                Text("与基准分支对比").tag("baseBranch")
                Text("指定 commit").tag("commit")
                Text("自定义要求").tag("custom")
            }.pickerStyle(.radioGroup)
            if target == "baseBranch" { TextField("基准分支", text: $branch).textFieldStyle(.roundedBorder) }
            if target == "commit" { TextField("commit SHA", text: $sha).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)) }
            if target == "custom" { TextField("审查重点", text: $instructions, axis: .vertical).lineLimit(3...6).textFieldStyle(.roundedBorder) }
            Toggle("在新对话中进行，不打断当前对话", isOn: $detached)
            Text("Codex 会在目标设备上读取代码并给出审查意见，不会修改文件。").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("取消") { dismiss() }; Button("开始审查") { model.startReview(payload, detached: detached); dismiss() }.buttonStyle(.borderedProminent).disabled(!valid) }
        }.padding(18).frame(width: 340)
    }
    private var valid: Bool {
        switch target { case "baseBranch": !branch.trimmingCharacters(in: .whitespaces).isEmpty; case "commit": sha.range(of: #"^[0-9a-fA-F]{7,40}$"#, options: .regularExpression) != nil; case "custom": !instructions.trimmingCharacters(in: .whitespaces).isEmpty; default: true }
    }
    private var payload: [String: Any] {
        switch target {
        case "baseBranch": ["type": "baseBranch", "branch": branch.trimmingCharacters(in: .whitespaces)]
        case "commit": ["type": "commit", "sha": sha.trimmingCharacters(in: .whitespaces)]
        case "custom": ["type": "custom", "instructions": instructions]
        default: ["type": "uncommittedChanges"]
        }
    }
}
