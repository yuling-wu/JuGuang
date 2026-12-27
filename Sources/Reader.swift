import SwiftUI
import NaturalLanguage

final class Reading: ObservableObject {
    static let guide = [
        "在 Codex 按 ⌃⌥K，把鼠标移到回复上，逐句高亮。",
        "第一次使用，在「系统设置 → 隐私与安全性 → 辅助功能」中允许句光。",
        "想用浮窗读？复制回复，按 ⌃⌥J。",
        "按空格读下一句，按 ← 回看上一句。",
        "试试「上下文」，也可以点「大小字」看看哪种更舒服。",
        "按 ⌃⌥L 开启纯亮带，按 ⌃⌥⇧L 加上文字高亮。"
    ]
    @Published var parts = guide
    @Published var index = 0
    @Published var guideMode = true
    @Published var notice = ""
    @Published var context = false
    @Published var accent = false
    @Published var size: CGFloat = 28
    @Published var rulerKey = "⌃⌥L"
    @Published var clipKey = "⌃⌥J"
    var toggleRuler: () -> Void = {}
    var present: () -> Void = {}
    var close: () -> Void = {}
    var isLast: Bool { index == parts.count - 1 }
    func move(_ step: Int) { index = max(0,min(index+step,parts.count-1)) }
    func resize(_ delta: CGFloat) { size = max(18,min(48,size+delta)) }
    func load(_ text: String) {
        let newParts = Segments.split(text)
        if newParts.isEmpty { notice = "没有读到文字，请先复制一段文本。" }
        else { index = 0; parts = newParts; guideMode = false; notice = "" }
        present()
    }
    func paste() { load(NSPasteboard.general.string(forType: .string) ?? "") }
    func clear() { index = 0; parts = Self.guide; guideMode = true; notice = "" }
}

private struct ActionStyle: ButtonStyle {
    var active = false
    var main = false
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13, weight:.medium))
            .padding(.horizontal,10).frame(height:32)
            .foregroundStyle(main ? Color.white : active ? Color.tealInk : Color.primary.opacity(0.84))
            .background(RoundedRectangle(cornerRadius:9,style:.continuous)
                .fill(main ? Color.evergreen : active ? Color.tealInk.opacity(0.13) : Color.primary.opacity(hover ? 0.08 : 0)))
            .opacity(configuration.isPressed ? 0.62 : 1).contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}
private extension Color {
    static let evergreen = Color(red:0.09,green:0.37,blue:0.32)
    static let tealInk = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        ? NSColor(srgbRed:0.49, green:0.85, blue:0.74, alpha:1)
        : NSColor(srgbRed:0.06, green:0.36, blue:0.30, alpha:1)
    })
    static let paper = Color(nsColor:NSColor(name:nil) { mode in
        mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        ? NSColor(srgbRed:0.105, green:0.124, blue:0.12, alpha:1)
        : NSColor(srgbRed:0.99, green:0.984, blue:0.966, alpha:1)
    })
}

struct ReaderView: View {
    @ObservedObject var state: Reading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var top: some View {
        HStack(spacing:3) {
            Button("单句") { state.context = false }.buttonStyle(ActionStyle(active:!state.context))
            Button("上下文") { state.context = true }.buttonStyle(ActionStyle(active:state.context))
            Divider().frame(height:16).padding(.horizontal,5)
            Button("大小字") { state.accent.toggle() }.buttonStyle(ActionStyle(active:state.accent))
                .help("放大并加粗词语的开头")
            Spacer()
            Button { state.resize(-2) } label: { Image(systemName:"textformat.size.smaller") }
                .help("缩小字号（−）").disabled(state.size <= 18)
            Button { state.resize(2) } label: { Image(systemName:"textformat.size.larger") }
                .help("放大字号（+）").disabled(state.size >= 48)
            Divider().frame(height:16).padding(.horizontal,5)
            Button { state.toggleRuler() } label: {
                HStack(spacing:5) { Image(systemName:"ruler"); Text("阅读尺"); Text(state.rulerKey).foregroundStyle(.secondary) }
            }.help("开启纯亮带。按 ⌃⌥⇧L 切换到带文字高亮的阅读尺。")
        }.buttonStyle(ActionStyle())
    }
    private func rendered(_ value: String) -> Text {
        let size = state.size
        let base = Font.system(size:size,weight:.regular)
        if !state.accent || value.count > 5000 { return Text(verbatim:value).font(base) }
        var styled = AttributedString(value)
        styled.font = .system(size:size*0.88)
        let words = NLTokenizer(unit:.word)
        words.string = value
        words.enumerateTokens(in:value.startIndex..<value.endIndex) { range, _ in
            let token = value[range]
            let n = token.count
            if n < 2 { return true }
            let mid = value.index(range.lowerBound,offsetBy:min((n+1)/2,4))
            if let a = AttributedString.Index(range.lowerBound,within:styled),
               let b = AttributedString.Index(mid,within:styled) {
                styled[a..<b].font = .system(size:size*1.10,weight:.semibold)
                styled[a..<b].foregroundColor = Color.tealInk
            }
            return true
        }
        return Text(styled)
    }
    private func neighbor(_ delta:Int) -> some View {
        let i = state.index+delta
        return Button { state.move(delta) } label: {
            Text(verbatim:state.parts.indices.contains(i) ? state.parts[i] : " ")
                .lineLimit(1).truncationMode(delta < 0 ? .head : .tail)
                .font(.system(size: min(19,state.size * 0.65)))
                .foregroundStyle(Color.primary.opacity(0.45)).frame(maxWidth:.infinity, alignment:.leading)
                .padding(.horizontal,20).frame(height:32).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!state.parts.indices.contains(i))
    }
    private var current: some View {
        GeometryReader { area in
            ScrollView(.vertical) {
                VStack(alignment:.leading,spacing:7) {
                    if state.context { neighbor(-1) }
                    rendered(state.parts[state.index])
                        .lineSpacing(state.size*0.35).kerning(0.35)
                        .fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .padding(.horizontal,20).padding(.vertical,15)
                        .background(RoundedRectangle(cornerRadius:14)
                            .fill(Color.tealInk.opacity(state.context ? 0.085 : 0)))
                        .overlay(alignment:.leading) {
                            Capsule().fill(Color.tealInk).frame(width:3).padding(.vertical,16)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { state.move(1) }
                    if state.context { neighbor(1) }
                }.padding(.horizontal,17)
                    .frame(maxWidth:840).frame(maxWidth:.infinity,minHeight:area.size.height)
            }.id(state.index)
        }
    }
    private var progress: some View {
        GeometryReader { geo in
            ZStack(alignment:.leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule().fill(Color.tealInk).frame(width:geo.size.width*CGFloat(state.index+1)/CGFloat(state.parts.count))
            }.frame(height:4).frame(maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { value in
                    let pct = max(0,min(1,value.location.x/max(geo.size.width,1)))
                    state.index = min(state.parts.count-1,Int(pct*CGFloat(state.parts.count)))
                })
        }.frame(height:14).help("点按或拖动以跳转")
    }
    private var bottom: some View {
        HStack(spacing:8) {
            Button { state.paste() } label: {
                HStack(spacing:5) { Image(systemName:"doc.on.clipboard"); Text("粘贴"); Text(state.clipKey).foregroundStyle(.secondary) }
            }.help("读取复制的文字（⌘V）")
            if !state.guideMode {
                Button { state.clear() } label: { Image(systemName:"trash") }.help("清空本次阅读，返回示例")
            }
            Spacer()
            Text((state.guideMode ? "示例  " : "") + "\(state.index+1) / \(state.parts.count)")
                .monospacedDigit().foregroundStyle(.secondary)
            Button { state.move(-1) } label: { Image(systemName:"arrow.left") }
                .disabled(state.index==0).opacity(state.index==0 ? 0.35 : 1).help("上一句（←）")
            Button { if state.isLast { state.index=0 } else { state.move(1) } } label: {
                HStack(spacing:6) {
                    Text(state.isLast ? "从头读" : "下一句")
                    Image(systemName:state.isLast ? "arrow.counterclockwise" : "space")
                }.frame(width:78)
            }.buttonStyle(ActionStyle(main:true)).help(state.isLast ? "返回第一句" : "下一句（空格或 →）")
        }.buttonStyle(ActionStyle())
    }
    var body: some View {
        VStack(spacing:10) {
            top
            if !state.notice.isEmpty {
                Text(state.notice).font(.callout).foregroundStyle(Color.tealInk)
            }
            current
            progress.padding(.horizontal,6)
            bottom
        }.padding(.horizontal,20).padding(.bottom,18).padding(.top,6)
            .frame(minWidth:540,minHeight:300)
            .background(Color.paper.ignoresSafeArea())
    }
}
