import AppKit
import SwiftUI
import SwiftTerm

/// One local PTY shell. The terminal view is owned here so switching panes or
/// conversations does not kill the process.
@MainActor final class LocalShellSession: NSObject, ObservableObject, Identifiable, LocalProcessTerminalViewDelegate {
    enum Kind: Equatable { case global, conversation(String) }
    let id = UUID().uuidString
    let kind: Kind
    @Published var title: String
    @Published private(set) var directory: String
    @Published private(set) var exitCode: Int32??
    let terminal: LocalProcessTerminalView
    var running: Bool { exitCode == nil }
    init(kind: Kind, directory: String?, title: String?) {
        self.kind = kind
        let plan = LocalShellLaunch.plan(requestedDirectory: directory)
        self.directory = plan.directory
        self.title = title ?? (plan.directory as NSString).lastPathComponent
        terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        super.init()
        terminal.processDelegate = self
        terminal.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        applyAppearance()
        start(plan)
    }
    private func start(_ plan: LocalShellLaunch.Plan) {
        exitCode = nil
        terminal.startProcess(executable: plan.executable, args: plan.arguments, environment: plan.environment, execName: plan.execName, currentDirectory: plan.directory)
    }
    func restart() { guard !running else { return }; terminal.resetToInitialState(); start(LocalShellLaunch.plan(requestedDirectory: directory)) }
    func terminate() { if running { terminal.terminate() } }
    func applyAppearance() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        terminal.nativeBackgroundColor = dark ? NSColor(calibratedWhite: 0.10, alpha: 1) : NSColor(calibratedWhite: 0.985, alpha: 1)
        terminal.nativeForegroundColor = dark ? NSColor(calibratedWhite: 0.90, alpha: 1) : NSColor(calibratedWhite: 0.12, alpha: 1)
        terminal.caretColor = .controlAccentColor
    }
    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        Task { @MainActor in if !title.isEmpty { self.title = String(title.prefix(60)) } }
    }
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL else { return }
        Task { @MainActor in self.directory = url.path }
    }
    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in self.exitCode = .some(exitCode) }
    }
}

/// All local shells. Only created by explicit user action; never exposed to
/// MCP, relay or the network. Processes end when the app terminates.
@MainActor final class LocalShellStore: ObservableObject {
    static let limit = 12
    @Published private(set) var sessions: [LocalShellSession] = []
    @Published var selectedGlobal: String?
    @Published var error: String?
    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.closeAll() } }
    }
    var globals: [LocalShellSession] { sessions.filter { $0.kind == .global } }
    func conversation(_ key: String) -> LocalShellSession? { sessions.first { $0.kind == .conversation(key) } }
    @discardableResult func newGlobal(directory: String? = nil) -> LocalShellSession? {
        guard let session = make(.global, directory: directory, title: nil) else { return nil }
        selectedGlobal = session.id; return session
    }
    /// Reuses the conversation's shell; starts one in its project directory otherwise.
    func shell(forConversation key: String, directory: String, title: String) -> LocalShellSession? {
        if let existing = conversation(key) { return existing }
        return make(.conversation(key), directory: directory, title: title)
    }
    private func make(_ kind: LocalShellSession.Kind, directory: String?, title: String?) -> LocalShellSession? {
        guard sessions.filter(\.running).count < Self.limit else { error = "本机终端已达 \(Self.limit) 个，请先关闭不用的终端"; return nil }
        error = nil
        let session = LocalShellSession(kind: kind, directory: directory, title: title)
        sessions.append(session); return session
    }
    func close(_ id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].terminate(); sessions.remove(at: index)
        if selectedGlobal == id { selectedGlobal = globals.last?.id }
    }
    func closeConversation(_ key: String) { if let s = conversation(key) { close(s.id) } }
    func closeAll() { for session in sessions { session.terminate() }; sessions.removeAll(); selectedGlobal = nil }
}
