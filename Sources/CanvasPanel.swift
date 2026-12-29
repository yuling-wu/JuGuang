import SwiftUI
import AppKit

private extension Color {
    static let ink = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        ? NSColor(srgbRed:0.49,green:0.85,blue:0.74,alpha:1)
        : NSColor(srgbRed:0.06,green:0.36,blue:0.30,alpha:1)
    })
    static let book = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        ? NSColor(srgbRed:0.105,green:0.124,blue:0.12,alpha:1)
        : NSColor(srgbRed:0.99,green:0.984,blue:0.966,alpha:1)
    })
}

struct CanvasView: View {
    @ObservedObject var model: CanvasSession
    @FocusState private var searching: Bool
    @State private var preview = false

    var body: some View {
        VStack(spacing:0) {
            toolbar.padding(.horizontal,15).padding(.vertical,11)
            Divider()
            if let snapshot = model.snapshot, let node = model.selected {
                HSplitView {
                    CanvasGraph(nodes:snapshot.nodes,selection:model.selection,focusToken:model.focusToken) { id in
                        model.select(id)
                    }
                    .id(snapshot.route.id)
                    .frame(minWidth:358,idealWidth:560,maxWidth:.infinity,maxHeight:.infinity)
                    inspector(node).frame(minWidth:287,idealWidth:312,maxWidth:350,maxHeight:.infinity)
                }.disabled(model.handingOff)
            } else {
                VStack(spacing:13) {
                    Image(systemName:"point.3.connected.trianglepath.dotted").font(.system(size:34)).foregroundStyle(Color.ink)
                    Text(model.problem).multilineTextAlignment(.center).font(.system(size:15,weight:.medium))
                    Text("仅在画布打开时读取本机保存的主对话。").font(.system(size:12)).foregroundStyle(.secondary)
                    Button("重新同步") { model.refresh(force:true) }.disabled(model.refreshing)
                }.padding(30).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .frame(minWidth:666,minHeight:422)
        .background(Color.book)
        .tint(Color.ink)
        .onChange(of:model.selection) { _,_ in preview = false }
        .onChange(of:model.snapshot?.route.id) { _,_ in preview = false }
    }

    private var toolbar: some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:model.snapshot?.route.title ?? "Codex 主对话")
                    .font(.system(size:14,weight:.semibold)).lineLimit(1)
                    .help(model.snapshot?.route.title ?? "等待主对话")
                HStack(spacing:6) {
                    Circle().fill(model.snapshot == nil ? Color.secondary : Color.ink).frame(width:6,height:6)
                    if let snapshot = model.snapshot {
                        let rounds = snapshot.nodes.filter { $0.kind == "问答" }.count
                        let topics = snapshot.nodes.filter { $0.kind == "主题" }.count
                        Text("\(snapshot.route.status) · \(rounds) 轮 · \(topics) 个主题")
                    } else { Text("等待同步") }
                }
                .font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                .help("按本地关键词归类，只读取用户文字和正式回答。")
            }.frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:6) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索对话",text:$model.search)
                    .textFieldStyle(.plain).focused($searching).frame(minWidth:86,idealWidth:130,maxWidth:194)
                    .onSubmit { model.find(1) }
                if !model.search.isEmpty {
                    let matches = model.results
                    let index = matches.firstIndex(of:model.selection).map { $0+1 } ?? 0
                    Text("\(index)/\(matches.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Button { model.find(-1) } label: { Image(systemName:"chevron.up") }.help("上一处").disabled(matches.isEmpty)
                    Button { model.find(1) } label: { Image(systemName:"chevron.down") }.help("下一处").disabled(matches.isEmpty)
                    Button { model.search = "" } label: { Image(systemName:"xmark.circle.fill") }.help("清空搜索")
                }
            }
            .font(.system(size:12)).buttonStyle(.plain).padding(.horizontal,9).frame(height:29)
            .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
            .onChange(of:model.search) { _,q in
                if !q.isEmpty, let id = model.results.first { model.select(id) }
            }
            .background(Button("查找") { searching = true }.keyboardShortcut("f").hidden())
            Button { if let s = model.snapshot { model.select(s.latest) } } label: {
                Label("最新",systemImage:"arrow.down.to.line")
            }.disabled(model.nodes.isEmpty).help("定位最新一轮")
            Button { model.refresh(force:true) } label: { Image(systemName:"arrow.clockwise") }
                .help("立即同步").disabled(model.refreshing)
        }
        .buttonStyle(.plain).disabled(model.handingOff)
    }

    private func inspector(_ node: KnowledgeNode) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:7) {
                Text(node.kind).fontWeight(.semibold).foregroundStyle(Color.ink)
                if node.turn > 0 { Text("第 \(node.turn) 轮").foregroundStyle(.secondary) }
                Spacer()
                if let parent = node.parent {
                    Button { model.select(parent) } label: { Label("上一级",systemImage:"arrow.turn.left.up") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }.font(.system(size:12)).padding(.horizontal,16).padding(.vertical,13)
            ScrollView {
                VStack(alignment:.leading,spacing:11) {
                    Text(verbatim:node.title).font(.system(size:17,weight:.semibold))
                    CanvasBody(text:node.body).equatable()
                }
                .textSelection(.enabled)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16).padding(.bottom,16)
            }.id(node.id)
            Divider()
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    Text("围绕此节点追问").font(.system(size:12,weight:.medium))
                    Spacer()
                    Button { preview = true } label: { Label("预览",systemImage:"eye") }
                        .buttonStyle(.plain).font(.system(size:12)).foregroundStyle(.secondary)
                        .popover(isPresented:$preview) {
                            VStack(alignment:.leading,spacing:10) {
                                Text("将填入的内容").font(.headline)
                                ScrollView { Text(verbatim:model.prompt).font(.system(size:13)).lineSpacing(4)
                                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                            }.padding(16).frame(width:340,height:280).background(Color.book)
                        }
                }
                TextField("想继续了解什么？",text:$model.question,axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(2...5).font(.system(size:14))
                    .padding(10).background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).stroke(Color.primary.opacity(0.12)))
                    .id(node.id)
                HStack {
                    Button { model.copyPrompt() } label: { Label("复制",systemImage:"doc.on.doc") }
                        .buttonStyle(.plain).help("复制摘录和追问")
                    Spacer()
                    Button { model.handOff() } label: {
                        HStack(spacing:6) {
                            Text("填入 Codex")
                            Image(systemName:"arrow.up.forward")
                        }
                        .padding(.horizontal,13).frame(height:31)
                        .background(Color(red:0.09,green:0.37,blue:0.32),in:RoundedRectangle(cornerRadius:9))
                        .foregroundStyle(.white)
                    }.buttonStyle(.plain).keyboardShortcut(.return,modifiers:[.command])
                    .help("填入主对话空白输入框，确认后自行发送（⌘↩）")
                }.font(.system(size:13,weight:.medium))
                Text(model.notice.isEmpty ? "附上节点摘录，确认后在 Codex 发送。" : model.notice)
                    .font(.system(size:11.5))
                    .foregroundStyle(model.notice.isEmpty ? Color.secondary : Color.ink)
                    .fixedSize(horizontal:false,vertical:true)
            }.padding(14)
        }.background(Color.book)
    }
}

private struct CanvasBody: View, Equatable {
    let text: String
    private var formatted: AttributedString {
        guard text.utf8.count < 90000 else { return AttributedString(text) }
        var out = AttributedString(), fenced = false
        for line in text.components(separatedBy:"\n") {
            if !out.characters.isEmpty { out.append(AttributedString("\n")) }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fenced.toggle() }
            let hashes = line.prefix { $0 == "#" }
            let heading = !hashes.isEmpty && hashes.count <= 6 && line.dropFirst(hashes.count).first == " "
            if !fenced && (heading || line == "我" || line == "Codex") {
                var span = AttributedString(heading ? String(line.dropFirst(hashes.count+1)) : line)
                span.font = .system(size:heading ? 14 : 12,weight:.semibold)
                span.foregroundColor = Color.ink
                out.append(span)
            } else { out.append(AttributedString(line)) }
        }
        return out
    }
    var body: some View {
        Text(formatted).font(.system(size:14)).lineSpacing(4).foregroundStyle(.primary.opacity(0.86))
    }
}

final class CanvasPanel: NSObject, NSWindowDelegate {
    private let model = CanvasSession()
    private(set) var open = false
    private(set) var panel: NSPanel?
    var isKey: Bool { panel?.isKeyWindow == true }
    private var previous: NSRunningApplication?
    private var suspended = false
    private func makePanel() -> NSPanel {
        let win = NSPanel(contentRect:NSRect(x:0,y:0,width:900,height:546),
                          styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        win.isFloatingPanel = true
        win.hidesOnDeactivate = false
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        win.title = "句光 · 知识画布"
        win.titlebarAppearsTransparent = true
        win.contentView = NSHostingView(rootView:CanvasView(model:model))
        win.contentMinSize = NSSize(width:666,height:422)
        win.setContentSize(NSSize(width:900,height:546))
        win.center()
        win.setFrameAutosaveName("JuGuangKnowledgeCanvas")
        win.delegate = self
        return win
    }
    func show() {
        if panel == nil { panel = makePanel() }
        if !NSApp.isActive { previous = NSWorkspace.shared.frontmostApplication }
        if suspended { model.stop(clear:true) }
        open = true
        suspended = false
        NSApp.activate(ignoringOtherApps:true)
        panel?.makeKeyAndOrderFront(nil)
        model.start()
    }
    func close(restore: Bool = true) {
        guard open else { return }
        open = false
        panel?.orderOut(nil)
        model.stop(clear:true)
        if restore, NSApp.isActive, let previous, !previous.isTerminated { previous.activate(options:[]) }
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool { close(); return false }
    func foreground(_ app:NSRunningApplication?) {
        guard open else { return }
        let inScope = app?.bundleIdentifier == CodexPage.id ||
            app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        if !inScope && !suspended {
            suspended = true
            panel?.orderOut(nil)
            model.stop(clear:false)
        } else if inScope && suspended {
            suspended = false
            panel?.orderFrontRegardless()
            model.start()
        } else if app?.bundleIdentifier == CodexPage.id {
            model.refresh()
        }
    }
}
