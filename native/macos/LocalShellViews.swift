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
                Image(systemName: "stop.circle").foregroundStyle(.secondary)
                Text(code.map { "Shell 已退出（\($0)）" } ?? "Shell 已结束").font(.caption)
                Spacer()
                Button("重新启动") { session.restart() }.controlSize(.small)
            }.padding(.horizontal, 12).padding(.vertical, 7).background(.quaternary.opacity(0.4))
        }
    }
}

/// Global terminal: independent tabs, starting in the home directory.
struct LocalShellPanel: View {
    @ObservedObject var store: LocalShellStore
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(store.globals) { session in ShellTab(session: session, selected: store.selectedGlobal == session.id, select: { store.selectedGlobal = session.id }, close: { store.close(session.id) }) }
                    }
                }
                Button { store.newGlobal() } label: { Image(systemName: "plus").frame(width: 24, height: 24) }.buttonStyle(.borderless).help("新建终端标签 ⌘T").keyboardShortcut("t", modifiers: .command)
            }.padding(.horizontal, 10).frame(height: 36)
            Divider()
            if let error = store.error { Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).padding(8) }
            if let session = store.globals.first(where: { $0.id == store.selectedGlobal }) ?? store.globals.last {
                ShellExitBanner(session: session)
                TerminalHost(session: session).id(session.id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "terminal").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
                    Text("本机终端").font(.headline)
                    Text("在这台 Mac 上运行命令，默认位于主目录。").font(.callout).foregroundStyle(.secondary)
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
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(session.running ? Color.green.opacity(0.7) : Color.secondary.opacity(0.4)).frame(width: 5, height: 5)
            Text(session.title).font(.system(size: 11)).lineLimit(1).frame(maxWidth: 140)
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }.buttonStyle(.borderless).help("关闭终端")
        }.padding(.horizontal, 9).frame(height: 26).background(selected ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()).onTapGesture(perform: select).help(session.directory)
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
                    Image(systemName: "terminal").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(session.directory).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Spacer()
                    Button("结束") { store.closeConversation(key) }.controlSize(.small).help("结束此对话的终端进程")
                }.padding(.horizontal, 12).frame(height: 32)
                Divider()
                ShellExitBanner(session: session)
                TerminalHost(session: session).id(session.id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "terminal").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary)
                    Text("对话终端").font(.headline)
                    Text(cwd).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    if let error = store.error { Text(error).font(.caption).foregroundStyle(.orange) }
                    Button("在项目目录打开") { _ = store.shell(forConversation: key, directory: cwd, title: title) }.buttonStyle(.borderedProminent)
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
