import AppKit
import SwiftUI
import SwiftTerm

/// Hosts a session's long-lived terminal view inside SwiftUI.
struct TerminalHost: NSViewRepresentable {
    @ObservedObject var session: LocalShellSession
    @Environment(\.colorScheme) private var colorScheme
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(session.terminal, to: container)
        DispatchQueue.main.async { session.terminal.window?.makeFirstResponder(session.terminal) }
        return container
    }
    func updateNSView(_ container: NSView, context: Context) {
        if session.terminal.superview !== container { container.subviews.forEach { $0.removeFromSuperview() }; attach(session.terminal, to: container) }
        session.applyAppearance()
    }
    private func attach(_ terminal: NSView, to container: NSView) {
        terminal.removeFromSuperview(); terminal.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(terminal)
        NSLayoutConstraint.activate([terminal.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6), terminal.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2), terminal.topAnchor.constraint(equalTo: container.topAnchor, constant: 4), terminal.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2)])
    }
}

struct ShellExitBanner: View {
    @ObservedObject var session: LocalShellSession
    var body: some View {
        if case .some(let code) = session.exitCode {
            HStack(spacing: 8) {
                Image(systemName: code == 0 || code == nil ? "checkmark.circle" : "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(code == 0 || code == nil ? Color.secondary : Color.orange)
                Text(code.map { "Shell 已退出 · 退出码 \($0)" } ?? "Shell 已结束").font(.system(size: 12))
                Spacer()
                Button { session.restart() } label: { Label("重新启动", systemImage: "arrow.clockwise") }.controlSize(.small)
            }.padding(.horizontal, 12).frame(height: 34).background(Color.primary.opacity(0.04))
                .overlay(alignment: .bottom) { Rectangle().fill(DS.hairline).frame(height: 1) }
        }
    }
}

/// Global terminal: independent tabs, starting in the home directory.
struct LocalShellPanel: View {
    @ObservedObject var store: LocalShellStore
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(store.globals) { session in ShellTab(session: session, selected: store.selectedGlobal == session.id, select: { store.selectedGlobal = session.id }, close: { store.close(session.id) }) }
                    }.padding(3).background(Color.primary.opacity(store.globals.isEmpty ? 0 : 0.045), in: RoundedRectangle(cornerRadius: 9))
                }
                HeaderIconButton(symbol: "plus", title: "新建终端标签 ⌘T") { store.newGlobal() }.keyboardShortcut("t", modifiers: .command)
            }.padding(.horizontal, 12).frame(height: 42)
            Rectangle().fill(DS.hairline).frame(height: 1)
            if let error = store.error { Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.orange).padding(.horizontal, 12).padding(.vertical, 8) }
            if let session = store.globals.first(where: { $0.id == store.selectedGlobal }) ?? store.globals.last {
                ShellExitBanner(session: session)
                TerminalHost(session: session).id(session.id)
            } else {
                VStack(spacing: 14) {
                    PanelEmptyState(symbol: "apple.terminal", title: "本机终端", detail: "在这台 Mac 上运行命令，默认位于主目录。").fixedSize(horizontal: false, vertical: true)
                    Button("打开终端") { store.newGlobal() }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.onAppear { if store.globals.isEmpty { store.newGlobal() } }
    }
}

private struct ShellTab: View {
    @ObservedObject var session: LocalShellSession
    let selected: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(session.running ? DiffColors.added : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
            Text(session.title).font(.system(size: 11.5, weight: selected ? .medium : .regular)).foregroundStyle(selected ? Color.primary : Color.secondary).lineLimit(1).frame(maxWidth: 150)
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 16) }
                .buttonStyle(QuietButtonStyle()).opacity(selected || hovering ? 1 : 0).help("关闭终端")
        }.padding(.leading, 9).padding(.trailing, 4).frame(height: 26)
            .background {
                if selected { RoundedRectangle(cornerRadius: 7).fill(DS.segmentThumb).shadow(color: .black.opacity(0.08), radius: 1.5, y: 0.5) }
                else if hovering { RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)) }
            }
            .contentShape(Rectangle()).onTapGesture(perform: select).onHover { hovering = $0 }.help(session.directory)
    }
}

/// Shell bound to one local conversation, opened in its project directory.
struct ConversationShellView: View {
    @ObservedObject var store: LocalShellStore
    let key: String
    let cwd: String
    let title: String
    var body: some View {
        VStack(spacing: 0) {
            if let session = store.conversation(key) {
                HStack(spacing: 8) {
                    Circle().fill(session.running ? DiffColors.added : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
                    Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text((session.directory as NSString).abbreviatingWithTildeInPath).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Spacer()
                    Button { store.closeConversation(key) } label: { Label("结束", systemImage: "stop.fill") }.controlSize(.small).help("结束此对话的终端进程")
                }.padding(.horizontal, 12).frame(height: 36)
                Rectangle().fill(DS.hairline).frame(height: 1)
                ShellExitBanner(session: session)
                TerminalHost(session: session).id(session.id)
            } else {
                VStack(spacing: 14) {
                    PanelEmptyState(symbol: "apple.terminal", title: "对话终端", detail: "在这个对话的项目目录里打开一个 Shell，和 Agent 共用同一份代码。").fixedSize(horizontal: false, vertical: true)
                    Text((cwd as NSString).abbreviatingWithTildeInPath).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                        .padding(.horizontal, 10).padding(.vertical, 6).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                    if let error = store.error { Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.orange) }
                    Button("在项目目录打开") { _ = store.shell(forConversation: key, directory: cwd, title: title) }.buttonStyle(.borderedProminent)
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
