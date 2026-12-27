import AppKit
import NaturalLanguage

// macOS Accessibility reports paragraph boxes reliably in Codex. Character
// bounds can be empty, so lay out a complete paragraph in its original box.
struct PageParagraph {
    let node: AXUIElement
    let frame: CGRect
    let text: String
    let linkRanges: [NSRange]
}

final class CodexPage {
    static let id = "com.openai.codex"
    let app: AXUIElement
    let pid: pid_t
    init(_ process: NSRunningApplication) {
        pid = process.processIdentifier
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
    }
    func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var object: CFTypeRef?
        AXUIElementCopyAttributeValue(node,key as CFString,&object)
        return object
    }
    func frame(_ node: AXUIElement) -> CGRect {
        var box = CGRect.zero
        if let raw = value(node,"AXFrame"), CFGetTypeID(raw) == AXValueGetTypeID() {
            AXValueGetValue(raw as! AXValue,.cgRect,&box)
        }
        return box
    }
    func classes(_ node: AXUIElement) -> [String] { value(node,"AXDOMClassList") as? [String] ?? [] }
    func children(_ node: AXUIElement) -> [AXUIElement] { value(node,"AXChildren") as? [AXUIElement] ?? [] }
    func role(_ node: AXUIElement) -> String { value(node,"AXRole") as? String ?? "" }
    private func prose(_ node: AXUIElement) -> Bool {
        let c = classes(node)
        return c.contains("markdown-prose-text") || c.contains(where:{$0.hasPrefix("Paragraph-")})
    }
    func paragraph(_ node: AXUIElement) -> PageParagraph? {
        let bounds = frame(node)
        guard bounds.width >= 16, bounds.height >= 12, bounds.height <= 1500 else {return nil}
        var text = "", links = [NSRange](), left = 180
        func collect(_ item:AXUIElement,_ depth:Int) -> Bool {
            left -= 1
            guard depth < 12, left > 0 else {return false}
            let kind = role(item)
            if kind == "AXStaticText" {
                guard let str = value(item,"AXValue") as? String else {return false}
                text += str
                return true
            }
            if ["AXImage","AXTextField","AXTextArea","AXMath","AXTable","AXButton"].contains(kind) {return false}
            let start = text.utf16.count
            for sub in children(item) { if !collect(sub,depth+1) {return false} }
            if kind == "AXLink" && text.utf16.count > start {
                links.append(NSRange(location:start,length:text.utf16.count-start))
            }
            return true
        }
        guard collect(node,0), !text.isEmpty, text.utf16.count <= 4000 else {return nil}
        return PageParagraph(node:node,frame:bounds,text:text,linkRanges:links)
    }
    private func hit(_ point:CGPoint) -> AXUIElement? {
        var leaf:AXUIElement?
        AXUIElementCopyElementAtPosition(app,Float(point.x),Float(point.y),&leaf)
        return leaf
    }
    // Only follow the branch under the pointer. Never read composer contents,
    // conversation titles, user bubbles or unrelated windows.
    func focusedWindow() -> AXUIElement? {
        guard let window = value(app,"AXFocusedWindow"), CFGetTypeID(window) == AXUIElementGetTypeID() else {return nil}
        return (window as! AXUIElement)
    }
    func windowFrame() -> CGRect {
        guard let window=focusedWindow() else {return .zero}
        return frame(window)
    }
    func find(_ point: CGPoint) -> PageParagraph? {
        guard windowFrame().contains(point) else {return nil}
        var cursor = hit(point), paragraphNode:AXUIElement?, transcript:AXUIElement?
        for _ in 0..<40 {
            guard let node = cursor else {break}
            let list = classes(node)
            if list.contains("bg-user-message") || list.contains("text-user-message") {return nil}
            if list.contains("markdown-prose-text") && frame(node).contains(point) {paragraphNode = node}
            if list.contains("thread-scroll-container") {transcript = node; break}
            if ["AXTextArea","AXTextField","AXMenu","AXMenuItem","AXButton","AXToolbar","AXWindow"].contains(role(node)) {return nil}
            guard let parent = value(node,"AXParent"), CFGetTypeID(parent)==AXUIElementGetTypeID() else {break}
            cursor = (parent as! AXUIElement)
        }
        if let group = paragraphNode, transcript != nil {return paragraph(group)}
        guard let root = transcript else {return nil}
        var budget = 140
        func descend(_ item: AXUIElement,_ depth:Int) -> AXUIElement? {
            budget -= 1
            guard budget >= 0, depth<23, frame(item).contains(point) else {return nil}
            let c = classes(item)
            if c.contains("bg-user-message") || c.contains("text-user-message") {return nil}
            if prose(item) {return item}
            for child in children(item).reversed() {
                if let result = descend(child,depth+1) {return result}
                if budget <= 0 {break}
            }
            return nil
        }
        if let group = descend(root,0) {return paragraph(group)}
        return nil
    }
}

final class PageInk: NSView {
    override var isFlipped: Bool { true }
    let storage = NSTextStorage()
    let layout = NSLayoutManager()
    let container = NSTextContainer()
    private(set) var sentences = [NSRange]()
    private(set) var active = -1
    private var origin = CGPoint.zero
    private var rows: [(rect:CGRect, characters:NSRange)] = []
    private(set) var clearRow: CGRect = .zero {
        didSet {
            guard oldValue != clearRow else {return}
            needsDisplay = true
            superview?.needsDisplay = true
        }
    }
    var shade: CGFloat = 0 { didSet { needsDisplay = true } }
    private var dark = false
    private var ink: NSColor { dark ? .white : NSColor(srgbRed:0.08,green:0.16,blue:0.15,alpha:1) }
    private var paper: NSColor { dark ? NSColor(srgbRed:0.12,green:0.15,blue:0.16,alpha:1) : NSColor(srgbRed:0.985,green:0.985,blue:0.96,alpha:1) }
    override init(frame:NSRect) {
        super.init(frame:frame)
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.lineFragmentPadding = 0
        layout.usesFontLeading = false
        setAccessibilityElement(false)
    }
    required init?(coder:NSCoder) {fatalError()}
    static func ranges(_ text:String) -> [NSRange] {
        let raw = text as NSString
        var found = [NSRange](), start = 0
        for part in Segments.split(text, literalText:true) {
            let piece = raw.range(of:part,options:.literal,range:NSRange(location:start,length:raw.length-start))
            guard piece.location != NSNotFound else {continue}
            found.append(piece)
            start = NSMaxRange(piece)
        }
        return found.isEmpty ? [NSRange(location:0,length:raw.length)] : found
    }
    func configure(_ text:String, links:[NSRange], accent:Bool, dark:Bool) -> Bool {
        self.dark = dark
        active = -1
        clearRow = .zero
        rows.removeAll(keepingCapacity:true)
        sentences = Self.ranges(text)
        container.containerSize = CGSize(width:bounds.width,height:100000)
        // Match the ruler by dimming surrounding text just once.
        let secondaryInk = shade > 0 ? ink : ink.withAlphaComponent(0.52)
        let length = text.utf16.count
        let full = NSRange(location:0,length:length)
        var stresses = [NSRange]()
        if accent {
            let tokenizer = NLTokenizer(unit:.word)
            tokenizer.string = text
            tokenizer.enumerateTokens(in:text.startIndex..<text.endIndex) { r,_ in
                let count = text[r].count
                if count>=2 {
                    let end = text.index(r.lowerBound,offsetBy:min(4,(count+1)/2))
                    stresses.append(NSRange(r.lowerBound..<end,in:text))
                }
                return true
            }
        }
        // Keep metrics fixed while the pointer moves so words never jump.
        let estimate = max(12,min(24,bounds.height / max(1,(bounds.height/23).rounded()) * 0.61))
        for factor:CGFloat in [1,0.96,0.91,0.85,0.78,0.70] {
            let size = estimate*factor
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            style.lineSpacing = round(size*0.15)
            let attr = NSMutableAttributedString(string:text,attributes:[
                .font:NSFont.systemFont(ofSize:size*(accent ? 0.93 : 1)),.foregroundColor:secondaryInk,.paragraphStyle:style])
            for r in stresses {attr.addAttribute(.font,value:NSFont.systemFont(ofSize:size*1.13,weight:.semibold),range:r)}
            for r in links {attr.addAttribute(.underlineStyle,value:NSUnderlineStyle.single.rawValue,range:r)}
            storage.setAttributedString(attr)
            layout.ensureLayout(for:container)
            let used = layout.usedRect(for:container)
            if used.height <= bounds.height+0.5 && used.width <= bounds.width+0.5 {
                origin = CGPoint(x:0,y:max(0,(bounds.height-used.height)/2))
                layout.removeTemporaryAttribute(.backgroundColor,forCharacterRange:full)
                layout.removeTemporaryAttribute(.foregroundColor,forCharacterRange:full)
                // Use TextKit’s visual rows. A sentence can wrap, and two
                // sentences can share one row, so track the two independently.
                let glyphs = layout.glyphRange(for:container)
                layout.enumerateLineFragments(forGlyphRange:glyphs) { fragment, _, _, range, _ in
                    let chars = self.layout.characterRange(forGlyphRange:range,actualGlyphRange:nil)
                    guard chars.length > 0 else {return}
                    let y = (fragment.minY + self.origin.y).rounded()
                    let bottom = (fragment.maxY + self.origin.y).rounded()
                    let row = CGRect(x:0,y:y,width:self.bounds.width,height:bottom-y)
                    self.rows.append((row,chars))
                }
                return !rows.isEmpty
            }
        }
        return false
    }
    private func focus(_ index:Int) {
        guard index != active, sentences.indices.contains(index) else {return}
        if sentences.indices.contains(active) {
            layout.removeTemporaryAttribute(.foregroundColor,forCharacterRange:sentences[active])
            layout.removeTemporaryAttribute(.backgroundColor,forCharacterRange:sentences[active])
        }
        active = index
        let highlight = dark ? NSColor(srgbRed:0.11,green:0.38,blue:0.33,alpha:1) : NSColor(srgbRed:1,green:0.89,blue:0.54,alpha:1)
        layout.addTemporaryAttributes([.backgroundColor:highlight,.foregroundColor:ink],forCharacterRange:sentences[index])
        needsDisplay = true
    }
    func follow(_ point: CGPoint) {
        guard let row = rows.first(where:{point.y < $0.rect.maxY}) ?? rows.last else {return}
        clearRow = row.rect
        let p = CGPoint(x:point.x,y:row.rect.midY-origin.y)
        let hit = layout.characterIndex(for:p,in:container,fractionOfDistanceBetweenInsertionPoints:nil)
        let idx = min(max(hit,row.characters.location),NSMaxRange(row.characters)-1)
        focus(sentences.firstIndex(where:{idx < NSMaxRange($0)}) ?? sentences.count-1)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard storage.length > 0 else {return}
        paper.setFill()
        bounds.fill()
        let glyphs = layout.glyphRange(for:container)
        layout.drawBackground(forGlyphRange:glyphs,at:origin)
        layout.drawGlyphs(forGlyphRange:glyphs,at:origin)
        guard shade > 0, !clearRow.isEmpty else {return}
        Ruler.overlayColor(shade).setFill()
        CGRect(x:0,y:0,width:bounds.width,height:clearRow.minY).fill()
        CGRect(x:0,y:clearRow.maxY,width:bounds.width,height:max(0,bounds.height-clearRow.maxY)).fill()
    }
}

// One click-through surface for both the shade and the text so there is no
// separate dimming window that could remain visible when focus is lost.
final class FocusSurface: NSView {
    let ink = PageInk(frame:.zero)
    override var isFlipped: Bool {true}
    var shade:CGFloat = 0 {
        didSet {ink.shade = shade; needsDisplay = true}
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        addSubview(ink)
        setAccessibilityElement(false)
    }
    required init?(coder:NSCoder) {fatalError()}
    var clearBand:CGRect {
        let row = ink.clearRow
        guard !row.isEmpty else {return .zero}
        return CGRect(x:0,y:ink.frame.minY + row.minY,width:bounds.width,height:row.height)
    }
    override func draw(_ dirtyRect:NSRect) {
        Ruler.overlayColor(shade).setFill()
        dirtyRect.fill(using:.copy)
        let opening = clearBand.intersection(dirtyRect)
        if !opening.isEmpty {
            NSColor.clear.setFill()
            opening.fill(using:.copy)
        }
    }
    static func coverage(paragraph:CGRect, window:CGRect, screen:CGRect, full:Bool, opacity:Int) -> CGRect {
        guard opacity > 0 else {return paragraph}
        if full {return screen}
        let clipped = screen.intersection(window)
        return clipped.contains(paragraph) ? clipped : paragraph
    }
}

final class InlineFocus {
    private let panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let surface = FocusSurface(frame:.zero)
    var ink:PageInk {surface.ink}
    private var timer:Timer?
    private var page:CodexPage?
    private var current:PageParagraph?
    private var lastPoint = CGPoint(x:-10000,y:-10000)
    private var lastScan:TimeInterval = 0
    private var lastHit: TimeInterval = 0
    var active:Bool {timer != nil}
    static let levels = [100, 85, Ruler.shadePercent, 55, 0]
    var opacity: Int = Ruler.shadePercent {didSet {hide()}}
    var fullScreen = false {didSet {hide()}}
    var accent = true {didSet {hide()}}
    var activityChanged: () -> Void = {}
    init() {
        panel.contentView = surface
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        panel.setAccessibilityElement(false)
    }
    func start() {
        guard !active else {return}
        let interval = Timer(timeInterval:1/24,repeats:true) { [weak self] _ in self?.tick() }
        timer = interval
        RunLoop.main.add(interval,forMode:.common)
        activityChanged()
        tick()
    }
    private func hide() {
        if panel.isVisible {panel.orderOut(nil)}
        if ink.storage.length > 0 {ink.storage.setAttributedString(NSAttributedString(string:""))}
        current = nil
        lastScan = 0
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        page = nil
        hide()
        activityChanged()
    }
    func tick() {
        guard let front = NSWorkspace.shared.frontmostApplication,front.bundleIdentifier == CodexPage.id,
              let screen = NSScreen.screens.first, NSEvent.pressedMouseButtons == 0 else {
            hide()
            return
        }
        if page?.pid != front.processIdentifier {
            hide()
            page = CodexPage(front)
        }
        guard let page else {return}
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x:mouse.x,y:screen.frame.maxY-mouse.y)
        update(point,page:page,top:screen.frame.maxY)
    }
    func update(_ point:CGPoint,page:CodexPage,top:CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        let changed = point != lastPoint
        lastPoint = point
        if let item=current, item.frame.contains(point), now-lastScan<0.32, page.frame(item.node)==item.frame {
            lastHit = now
            if changed {ink.follow(CGPoint(x:point.x-item.frame.minX,y:point.y-item.frame.minY))}
            return
        }
        if current == nil && !changed && now-lastScan < 0.075 {return}
        lastScan = now
        guard let item = page.find(point), item.frame.contains(point) else {
            // Chromium may need a second hit test when crossing paragraphs.
            // Briefly retain the last sentence across a small gap, never on
            // another app, a different screen or after the content moved.
            if let old = current, now-lastHit < 0.14,
               old.frame.insetBy(dx:-14,dy:-45).contains(point),
               panel.frame.contains(CGPoint(x:point.x,y:top-point.y)),
               page.frame(old.node)==old.frame {return}
            if current != nil {hide()}
            return
        }
        let f = item.frame
        let display = CGRect(x:f.minX,y:top-f.maxY,width:f.width,height:f.height)
        guard let screen = NSScreen.screens.first(where:{$0.visibleFrame.contains(display)}) else {hide(); return}
        let win = page.windowFrame()
        let window = CGRect(x:win.minX,y:top-win.maxY,width:win.width,height:win.height)
        guard window.contains(display) else {hide();return}
        let area = FocusSurface.coverage(paragraph:display,window:window,screen:screen.frame,full:fullScreen,opacity:opacity)
        let textFrame = CGRect(x:display.minX-area.minX,y:area.maxY-display.maxY,width:f.width,height:f.height)
        lastHit = now
        if let old = current, old.frame == f, old.text == item.text, old.linkRanges == item.linkRanges,
           panel.frame == area, ink.frame == textFrame {
            current = item
            if changed {ink.follow(CGPoint(x:point.x-f.minX,y:point.y-f.minY))}
            return
        }
        if panel.frame != area {panel.setFrame(area,display:false)}
        surface.shade = CGFloat(opacity)/100
        ink.frame = textFrame
        let dark = NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        guard ink.configure(item.text,links:item.linkRanges,accent:accent,dark:dark) else {hide(); return}
        ink.follow(CGPoint(x:point.x-f.minX,y:point.y-f.minY))
        ink.needsDisplay = true
        current = item
        panel.displayIfNeeded()
        if !panel.isVisible {panel.orderFrontRegardless()}
    }
    var visible:Bool {panel.isVisible}
}
