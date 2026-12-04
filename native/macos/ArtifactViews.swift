import SwiftUI
import WebKit
import PDFKit
import UniformTypeIdentifiers

struct ArtifactReference: Identifiable, Hashable {
    let path: String
    let title: String
    var id: String { path }
    var ext: String { URL(fileURLWithPath: path).pathExtension.lowercased() }
    var symbol: String { ["html", "htm", "svg"].contains(ext) ? "safari" : ["png", "jpg", "jpeg", "webp", "gif"].contains(ext) ? "photo" : ext == "pdf" ? "doc.richtext" : ["md", "markdown", "txt"].contains(ext) ? "doc.plaintext" : ["json", "yaml", "yml", "toml", "xml"].contains(ext) ? "curlybraces" : ["csv", "xlsx", "xls"].contains(ext) ? "tablecells" : ext.isEmpty ? "doc" : "chevron.left.forwardslash.chevron.right" }
    /// Hue per file family so a list of artifacts scans by type at a glance.
    var tint: Color { ["html", "htm", "svg"].contains(ext) ? .blue : ["png", "jpg", "jpeg", "webp", "gif"].contains(ext) ? .purple : ext == "pdf" ? .red : ["md", "markdown", "txt"].contains(ext) ? .gray : ["json", "yaml", "yml", "toml", "xml"].contains(ext) ? .orange : ["csv", "xlsx", "xls"].contains(ext) ? .green : .teal }
    static func extract(_ value: [String: Any]) -> [ArtifactReference] {
        guard ["assistant_message", "file_change"].contains(value["type"] as? String ?? "") else { return [] }
        var result = (value["changes"] as? [[String: Any]] ?? []).compactMap { c -> ArtifactReference? in guard let p = c["path"] as? String, !p.isEmpty else { return nil }; return .init(path: p, title: URL(fileURLWithPath: p).lastPathComponent) }
        let text = value["text"] as? String ?? ""
        if let regex = try? NSRegularExpression(pattern: #"!?\[([^\]\n]+)\]\(<?([^\)\n>]+)>?\)"#) {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let a = Range(match.range(at: 1), in: text), let b = Range(match.range(at: 2), in: text) else { continue }
                let path = String(text[b]); if path.contains("://") || path.hasPrefix("#") || path.hasPrefix("mailto:") { continue }
                result.append(.init(path: path.removingPercentEncoding ?? path, title: String(text[a])))
            }
        }
        var seen = Set<String>(); return result.filter { seen.insert($0.path).inserted }
    }
}
struct ArtifactPreview: Identifiable {
    let id = UUID()
    let title: String
    let source: String
    let filename: String
    var data: Data?
    var error: String?
    var mime = ""
    var text: String? { data.flatMap { String(data: $0, encoding: .utf8) } }
    var copyText: String? { if ext == "pdf" || mime == "application/pdf" { return data.flatMap { PDFDocument(data: $0)?.string } }; return text }
    var ext: String { URL(fileURLWithPath: filename).pathExtension.lowercased() }
    var isHTML: Bool { ["html", "htm", "svg"].contains(ext) || ["text/html", "image/svg+xml"].contains(mime) }
}
extension AppModel {
    var artifactReferences: [ArtifactReference] { var seen = Set<String>(); return messages.flatMap(\.artifacts).filter { seen.insert($0.id).inserted } }
    func previewCode(_ code: String, language: String) { let ext = ["html", "svg", "json", "css", "md"].contains(language) ? language : "txt"; artifact = ArtifactPreview(title: language.isEmpty ? "代码片段" : language.uppercased() + " 片段", source: "当前对话 · 代码块", filename: "artifact." + ext, data: Data(code.utf8)) }
    func previewFile(_ reference: ArtifactReference) {
        guard let selected else { return }
        let preview = ArtifactPreview(title: reference.title, source: deviceName(selected.deviceId), filename: reference.path); artifact = preview
        Task {
            do {
                let result = try await host.call("artifact", ["key": selected.id, "path": reference.path]) as? [String: Any] ?? [:]
                guard let raw = result["dataBase64"] as? String, raw.count <= 12 * 1024 * 1024, let data = Data(base64Encoded: raw), data.count <= ArtifactFiles.limit else { throw appError("工件内容无效或超过预览上限") }
                if artifact?.id == preview.id { artifact?.data = data; artifact?.mime = result["mime"] as? String ?? "" }
            } catch { if artifact?.id == preview.id { artifact?.error = error.localizedDescription } }
        }
    }
}
/// Files a reply links to, as one compact list card (three rows, then an expander).
struct ArtifactList: View {
    @Environment(AppModel.self) var model
    let references: [ArtifactReference]
    @State private var expanded = false
    var body: some View {
        if references.count == 1, let only = references.first { ArtifactCard(reference: only) } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.doc").font(.system(size: 12)).foregroundStyle(DS.textMuted)
                    Text("\(references.count) 个文件").font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.85))
                    Spacer()
                }.padding(.horizontal, 14).frame(height: 38)
                Rectangle().fill(DS.hairline).frame(height: 0.5)
                VStack(spacing: 0) {
                    ForEach(expanded ? references : Array(references.prefix(3))) { reference in
                        Button { model.previewFile(reference) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: reference.symbol).font(.system(size: 12)).foregroundStyle(DS.textMuted).frame(width: 16)
                                Text(reference.title).font(.system(size: 12.5)).foregroundStyle(Color.primary.opacity(0.85)).lineLimit(1)
                                Text(URL(fileURLWithPath: reference.path).lastPathComponent).font(.system(size: 12)).foregroundStyle(DS.textFaint).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 6)
                                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .medium)).foregroundStyle(DS.textFaint)
                            }.padding(.horizontal, 14).frame(height: 30).contentShape(Rectangle())
                        }.buttonStyle(QuietButtonStyle()).help("打开预览 · " + reference.path)
                    }
                }.padding(.vertical, 4)
                if references.count > 3 {
                    Rectangle().fill(DS.hairline).frame(height: 0.5)
                    Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                        HStack(spacing: 5) { Text(expanded ? "收起" : "还有 \(references.count - 3) 个文件"); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(expanded ? 180 : 0)) }
                            .font(.system(size: 12.5)).foregroundStyle(DS.textMuted).padding(.horizontal, 14).frame(height: 34).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.strongLine, lineWidth: 0.5))
        }
    }
}
struct ArtifactCard: View {
    @Environment(AppModel.self) var model
    let reference: ArtifactReference
    /// Fills the inspector width and shows the folder path instead of the file name.
    var wide = false
    @State private var hovering = false
    private var detail: String {
        guard wide else { return URL(fileURLWithPath: reference.path).lastPathComponent }
        let folder = (reference.path as NSString).deletingLastPathComponent
        return folder.isEmpty ? reference.path : (folder as NSString).abbreviatingWithTildeInPath
    }
    var body: some View {
        Button { model.previewFile(reference) } label: {
            HStack(spacing: 11) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: reference.symbol).font(.system(size: 15, weight: .regular)).foregroundStyle(reference.tint)
                        .frame(width: 34, height: 38).background(reference.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    if !reference.ext.isEmpty {
                        Text(reference.ext.prefix(4).uppercased()).font(.system(size: 7, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            .padding(.horizontal, 3).frame(height: 11).background(reference.tint.opacity(0.85), in: RoundedRectangle(cornerRadius: 3)).offset(x: 4, y: 3)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(reference.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 10)
                Image(systemName: "arrow.up.forward.square").font(.system(size: 12)).foregroundStyle(hovering ? Color.agentAccent : Color.secondary.opacity(0.5))
            }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: wide ? .infinity : 420, alignment: .leading)
                .background(hovering ? Color.primary.opacity(0.04) : DS.codeSurface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(hovering ? 0.13 : 0.08), lineWidth: 0.75)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }.animation(.easeOut(duration: 0.12), value: hovering).help("打开预览 · " + reference.path)
    }
}
struct ArtifactPreviewView: View {
    let artifact: ArtifactPreview
    @Environment(AppModel.self) var model
    @State private var source = false
    @State private var compact = false
    @State private var copied = false
    private var format: String { artifact.ext.isEmpty ? "FILE" : artifact.ext.uppercased() }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text").font(.system(size: 14)).foregroundStyle(.secondary)
                Text(artifact.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(format).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.tertiary).padding(.horizontal, 5).padding(.vertical, 3).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
                Spacer(minLength: 4)
                iconButton(model.artifactExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", model.artifactExpanded ? "返回并排预览" : "专注预览") { model.artifactExpanded.toggle() }
                iconButton("xmark", "关闭工件预览") { model.artifact = nil }.keyboardShortcut(.cancelAction)
            }.padding(.leading, model.artifactExpanded ? DS.trafficLightInset : 16).padding(.trailing, 12).frame(height: DS.headerHeight).windowDragArea()
            Divider().opacity(0.6)
            HStack(spacing: 5) {
                if artifact.isHTML || ["md", "markdown"].contains(artifact.ext) {
                    previewTab("预览", symbol: "rectangle", selected: !source) { source = false }
                    previewTab(artifact.isHTML ? "代码" : "源文件", symbol: "chevron.left.forwardslash.chevron.right", selected: source) { source = true }
                } else { Label(artifact.ext == "pdf" ? "文档" : artifact.mime.hasPrefix("image/") ? "图片" : "内容", systemImage: "doc.viewfinder").font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 4) }
                Spacer(minLength: 4)
                if artifact.isHTML && !source {
                    iconButton(compact ? "desktopcomputer" : "iphone", compact ? "自适应宽度" : "窄屏预览") { compact.toggle() }
                    Divider().frame(height: 14).padding(.horizontal, 3)
                }
                if let text = artifact.copyText { iconButton(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制内容") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true } }
                if artifact.data != nil { iconButton("arrow.down.to.line", "另存为…", action: save) }
            }.padding(.horizontal, 12).frame(height: 40).background(Color(nsColor: .textBackgroundColor).opacity(0.5))
            Divider().opacity(0.5)
            ScrollView { ArtifactHistoryRows().padding(.horizontal, 14).padding(.vertical, 8) }
                .frame(height: min(180, 40 + max(20, CGFloat(model.childHistoryItems.count) * 44)))
            Divider()
            canvas
            HStack(spacing: 5) {
                Image(systemName: "desktopcomputer").font(.system(size: 10))
                Text(artifact.source).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if artifact.isHTML { Text("静态预览").help("脚本和外部资源已禁用") }
                if let data = artifact.data { Text("· " + ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)).monospacedDigit() }
            }.font(.system(size: 10)).foregroundStyle(.tertiary).padding(.horizontal, 16).frame(height: 30)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
            .historyNavigation(parent: model.selectedID ?? "", leading: model.artifactExpanded ? DS.trafficLightInset : 12)
    }
    private var canvas: some View {
        GeometryReader { geometry in
            content
                .frame(width: compact && artifact.isHTML && !source ? min(375, max(1, geometry.size.width - 32)) : max(1, geometry.size.width - 32), height: max(1, geometry.size.height - 24))
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
                .shadow(color: .black.opacity(0.035), radius: 8, y: 3)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
    @ViewBuilder private var content: some View {
        if let error = artifact.error {
            VStack(spacing: 12) { Image(systemName: "doc.questionmark").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary); Text("无法打开预览").font(.system(size: 14, weight: .medium)); Text(error).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let data = artifact.data {
            if artifact.isHTML && !source, let text = artifact.text { StaticHTMLPreview(text: text, svg: artifact.ext == "svg") }
            else if artifact.ext == "pdf" || artifact.mime == "application/pdf" { PDFArtifactView(data: data) }
            else if let image = NSImage(data: data), artifact.text == nil || artifact.mime.hasPrefix("image/") { GeometryReader { geometry in Image(nsImage: image).resizable().scaledToFit().frame(width: max(1, geometry.size.width - 40), height: max(1, geometry.size.height - 40)).padding(20) }.background(Color.primary.opacity(0.025)) }
            else if let text = artifact.text, ["md", "markdown"].contains(artifact.ext) && !source {
                // Markdown documents read as documents, using the same renderer as chat replies.
                ScrollView { MarkdownContent(text: String(text.prefix(300000))).padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: DS.readingWidth, alignment: .leading).frame(maxWidth: .infinity) }
            }
            else if let text = artifact.text {
                VStack(spacing: 0) {
                    ArtifactSourceView(text: String(text.prefix(300000)), language: artifact.ext)
                    if text.count > 300000 { Text("显示前 300,000 字符 · 复制或另存为可获取完整内容").font(.system(size: 10)).foregroundStyle(.secondary).padding(8) }
                }
            }
            else { ContentUnavailableView("暂不支持此格式", systemImage: "doc", description: Text("可另存为后查看。")) }
        } else { VStack(spacing: 14) { ProgressView().controlSize(.small); Text("正在读取工件").font(.system(size: 12)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
    private func iconButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View { HeaderIconButton(symbol: symbol, title: title, action: action) }
    private func previewTab(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 11, weight: selected ? .medium : .regular)).foregroundStyle(selected ? Color.primary : .secondary).padding(.horizontal, 10).frame(height: 27).background(selected ? Color.primary.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 6)) }.buttonStyle(.plain)
    }
    private func save() { guard let data = artifact.data else { return }; let panel = NSSavePanel(); panel.nameFieldStringValue = URL(fileURLWithPath: artifact.filename).lastPathComponent; panel.begin { response in if response == .OK, let url = panel.url { do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() } } } }
}
struct ArtifactSourceView: NSViewRepresentable {
    let text: String
    let language: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .noBorder
        let view = NSTextView(); view.isEditable = false; view.isSelectable = true; view.isRichText = false; view.font = .monospacedSystemFont(ofSize: 12, weight: .regular); view.textColor = .labelColor; view.backgroundColor = .textBackgroundColor
        view.textContainerInset = NSSize(width: 18, height: 18); view.isHorizontallyResizable = true; view.isVerticallyResizable = true; view.textContainer?.widthTracksTextView = false; view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 4
        let value = NSMutableAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
        if language != "txt" {
            let rules: [(String, NSColor)] = [(#"\b(?:true|false|null|nil|let|var|const|func|function|return|import|from|class|struct|if|else|async|await|export)\b"#, .systemPurple), (#"</?[a-zA-Z][^>\n]*>"#, .systemBlue), (#""(?:[^"\\]|\\.)*"|'[^'\n]*'"#, .systemGreen), (#"//[^\n]*|<!--(?s:.*?)-->"#, .secondaryLabelColor)]
            for (pattern, color) in rules { if let regex = try? NSRegularExpression(pattern: pattern) { for match in regex.matches(in: text, range: NSRange(location: 0, length: value.length)) { value.addAttribute(.foregroundColor, value: color, range: match.range) } } }
        }
        view.textStorage?.setAttributedString(value); view.sizeToFit(); view.setAccessibilityLabel("工件源码"); scroll.documentView = view; return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {}
}
struct PDFArtifactView: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.document = PDFDocument(data: data); return v }
    func updateNSView(_ view: PDFView, context: Context) {}
}
struct StaticHTMLPreview: NSViewRepresentable {
    let text: String
    let svg: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config); view.navigationDelegate = context.coordinator
        let rule = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "artifact-local-only", encodedContentRuleList: rule) { rules, error in
            guard let rules, error == nil else { view.loadHTMLString("<p>预览加载失败，请查看源码。</p>", baseURL: nil); return }
            config.userContentController.add(rules)
            let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; script-src 'none'; frame-src 'none'; connect-src 'none'; form-action 'none'; base-uri 'none'\">"
            view.loadHTMLString(policy + (svg ? "<style>body{margin:24px}svg{max-width:100%;height:auto}</style>" : "") + text, baseURL: nil)
        }
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) { decisionHandler(navigationAction.navigationType == .other && navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel) }
    }
}
