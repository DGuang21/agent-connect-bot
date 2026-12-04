import SwiftUI

struct ComposerAttachments: View {
    @Environment(AppModel.self) var model
    var body: some View {
        if !model.composer.attachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) { ForEach(model.composer.attachments) { attachment in
                    HStack(spacing: 6) {
                        if attachment.text == nil, let image = NSImage(data: attachment.bytes) { Image(nsImage: image).resizable().scaledToFill().frame(width: 26, height: 26).clipped().clipShape(RoundedRectangle(cornerRadius: 5)) }
                        else { Image(systemName: "doc.text").foregroundStyle(.secondary) }
                        Text(attachment.name).lineLimit(1).frame(maxWidth: 140)
                        Button { model.composer.attachments.removeAll { $0.id == attachment.id } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).accessibilityLabel("移除 " + attachment.name)
                    }.font(.system(size: 11)).padding(7).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                } }
            }
        }
    }
}
struct ComposerSelections: View {
    @Environment(AppModel.self) var model
    var body: some View {
        if !model.composer.skill.isEmpty || !model.composer.goal.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if !model.composer.skill.isEmpty {
                        chip(model.capabilities.skills.first { $0.id == model.composer.skill }?.name ?? model.composer.skill, symbol: "wand.and.stars") { model.composer.skill = "" }
                    }
                    if !model.composer.goal.isEmpty { chip(model.composer.goal, symbol: "scope") { model.composer.goal = "" } }
                }
            }
        }
    }
    private func chip(_ title: String, symbol: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) { Image(systemName: symbol); Text(title).lineLimit(1).frame(maxWidth: 200); Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)) }.buttonStyle(.plain).accessibilityLabel("移除 " + title) }
            .font(.system(size: 10)).foregroundStyle(Color.agentAccent).padding(.horizontal, 9).padding(.vertical, 6).background(Color.agentAccent.opacity(0.075), in: Capsule()).help(title)
    }
}
/// Kimi Code's strip above the composer: quiet capsules for the plan's progress
/// and the active goal, each opening the full list in a popover.
struct ComposerStatusPills: View {
    @Environment(AppModel.self) var model
    @Environment(ConversationState.self) private var chat
    @State private var showPlan = false
    @State private var showChildren = false
    private var completed: Int { model.planSteps.filter { $0.status == "completed" }.count }
    var body: some View {
        let children = model.childHistoryItems
        if !model.planSteps.isEmpty || !model.goalSummary.isEmpty || !children.isEmpty {
            HStack(spacing: 6) {
                if !children.isEmpty {
                    let running = children.filter { $0.running || $0.agentStatus == "running" }.count
                    Button { if children.count == 1 { model.openChild(children[0].historyKey) } else { showChildren.toggle() } } label: {
                        HStack(spacing: 6) {
                            if running > 0 { RunningRing(size: 11) } else { Image(systemName: "person.2").font(.system(size: 12)) }
                            Text("子 Agent").font(.system(size: 12.5))
                            Text(running > 0 ? "\(running)/\(children.count)" : "\(children.count)").font(.system(size: 12.5)).monospacedDigit().foregroundStyle(DS.textFaint)
                        }.foregroundStyle(Color.primary.opacity(0.75)).padding(.horizontal, 10).frame(height: 28)
                            .background(DS.composer, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.hairline))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(running > 0 ? "\(running) 个子 Agent 正在运行" : "查看子 Agent")
                        .popover(isPresented: $showChildren, arrowEdge: .top) { SubagentList { showChildren = false }.environment(model) }
                }
                if !model.planSteps.isEmpty {
                    pill(symbol: "checklist", title: completed == model.planSteps.count ? "计划已完成" : "当前进度", detail: "\(completed)/\(model.planSteps.count)") { showPlan.toggle() }
                        .popover(isPresented: $showPlan, arrowEdge: .top) { TaskProgressView(alwaysExpanded: true).environment(model).environment(chat).frame(width: 360).padding(6) }
                }
                if !model.goalSummary.isEmpty { pill(symbol: "scope", title: "目标", detail: nil) { showPlan.toggle() }.help(model.goalSummary) }
            }
        }
    }
    private func pill(symbol: String, title: String, detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12))
                Text(title).font(.system(size: 12.5))
                if let detail { Text(detail).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(DS.textFaint) }
            }.foregroundStyle(Color.primary.opacity(0.75)).padding(.horizontal, 10).frame(height: 28)
                .background(DS.composer, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.hairline))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct TaskProgressView: View {
    @Environment(AppModel.self) var model
    @Environment(ConversationState.self) private var chat
    var alwaysExpanded = false
    @State private var userExpanded = false
    private var expanded: Bool { alwaysExpanded || userExpanded }
    private var completed: Int { model.planSteps.filter { $0.status == "completed" }.count }
    private var activeStep: String? { model.planSteps.first { ["inProgress", "in_progress"].contains($0.status) }?.text }
    var body: some View {
        if !model.planSteps.isEmpty || !model.goalSummary.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(.easeOut(duration: 0.18)) { userExpanded.toggle() } } label: {
                    HStack(spacing: 9) {
                        Image(systemName: completed == model.planSteps.count && !model.planSteps.isEmpty ? "checkmark.circle.fill" : "list.bullet.clipboard").foregroundStyle(Color.agentAccent)
                        Text(model.planSteps.isEmpty ? "当前目标" : completed == model.planSteps.count ? "计划已完成" : "任务计划").font(.system(size: 12, weight: .semibold))
                        if !model.planSteps.isEmpty {
                            Text("\(completed) / \(model.planSteps.count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                            ProgressView(value: Double(completed), total: Double(max(1, model.planSteps.count))).progressViewStyle(.linear).frame(width: 60).tint(.agentAccent)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle()).padding(12)
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起任务计划" : "展开任务计划")
                if !expanded, let preview = activeStep ?? (model.planSteps.isEmpty && !model.goalSummary.isEmpty ? model.goalSummary : nil) {
                    Text(preview).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal, 12).padding(.bottom, 12).padding(.top, -4)
                }
                if expanded {
                    Divider().opacity(0.4).padding(.horizontal, 12)
                    VStack(alignment: .leading, spacing: 11) {
                        if !model.goalSummary.isEmpty { Label(model.goalSummary, systemImage: "scope").font(.callout).textSelection(.enabled) }
                        ForEach(model.planSteps) { step in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: step.status == "completed" ? "checkmark.circle.fill" : ["inProgress", "in_progress"].contains(step.status) ? "circle.lefthalf.filled" : "circle").foregroundStyle(step.status == "completed" ? Color.agentAccent : .secondary).frame(width: 14)
                                Text(step.text).font(.system(size: 12)).foregroundStyle(step.status == "completed" ? .secondary : .primary).textSelection(.enabled)
                            }
                        }
                    }.padding(12)
                }
            }.background(DS.codeSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.hairline))
        }
    }
}
