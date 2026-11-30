import SwiftUI

struct ComposerAttachments: View {
    @EnvironmentObject var model: AppModel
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
    @EnvironmentObject var model: AppModel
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
struct TaskProgressView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var chat: ConversationState
    @State private var expanded = false
    private var completed: Int { model.planSteps.filter { $0.status == "completed" }.count }
    private var activeStep: String? { model.planSteps.first { ["inProgress", "in_progress"].contains($0.status) }?.text }
    var body: some View {
        if !model.planSteps.isEmpty || !model.goalSummary.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() } } label: {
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
