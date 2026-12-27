import AppKit
import CoreText

// The strip is independent of the Accessibility scan. Only the coloured
// marker moves over the original text, with neither selection nor reflow.
final class RulerMarker: NSView {
    private(set) var rows = [CGRect]()
    private(set) var strip = CGRect.zero
    private var previous = CGRect.zero
    override var isFlipped:Bool {true}

    func show(rows:[CGRect], strip:CGRect) {
        guard self.rows != rows || self.strip != strip else {return}
        previous = self.strip
        self.rows = rows
        self.strip = strip
        if !previous.isEmpty {setNeedsDisplay(previous.insetBy(dx:0,dy:-2))}
        if !strip.isEmpty {setNeedsDisplay(strip.insetBy(dx:0,dy:-2))}
    }

    override func draw(_ dirtyRect:CGRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using:.copy)
        guard !strip.isEmpty,strip.intersects(dirtyRect) else {return}
        let tint = NSColor(srgbRed:1,green:0.77,blue:0.04,alpha:0.32)
        let shapes = NSBezierPath()
        for row in rows where row.intersects(strip) {
            shapes.appendRoundedRect(row,xRadius:3,yRadius:3)
        }
        if shapes.isEmpty {return}
        NSGraphicsContext.saveGraphicsState()
        shapes.addClip()
        NSBezierPath(rect:strip).addClip()
        let edge = min(0.24, 8/strip.height)
        let gradient = NSGradient(colors:[tint.withAlphaComponent(0),tint,tint,tint.withAlphaComponent(0)],
                                  atLocations:[0,edge,1-edge,1],colorSpace:.sRGB)
        gradient?.draw(from:CGPoint(x:0,y:strip.minY),to:CGPoint(x:0,y:strip.maxY),options:[])
        NSGraphicsContext.restoreGraphicsState()
    }
}

// Run all AX calls on the same serial worker, never on the ruler's 45 Hz timer.
final class RulerTextMap {
    private let page:CodexPage
    private var root:AXUIElement?
    private var anchor: (AXUIElement,CGRect)?
    private var previousWindow = CGRect.zero
    private var previousRows = [CGRect]()
    private var refreshed:TimeInterval = 0
    init(_ app:NSRunningApplication) {page=CodexPage(app)}

    func visibleRows() -> [CGRect] {
        let now = ProcessInfo.processInfo.systemUptime
        guard let window = page.focusedWindow() else {return []}
        let area = page.frame(window)
        guard !area.isEmpty else {return []}
        var shift:CGFloat?
        if let (node,old) = anchor, previousWindow == area, now-refreshed<0.55 {
            let live = page.frame(node)
            if old == live {return previousRows}
            if live.size == old.size && live.minX == old.minX {shift = live.minY-old.minY}
        }
        if let root, !page.frame(root).intersects(area) {self.root=nil}
        if root == nil || area != previousWindow || now-refreshed > 1.5 {
            var left = 360
            func locate(_ node:AXUIElement,_ depth:Int) -> AXUIElement? {
                left -= 1
                guard left>0,depth<34 else {return nil}
                if page.classes(node).contains("thread-scroll-container") {return node}
                if depth>8 {
                    let f=page.frame(node)
                    if f.width>0 && (f.width<100 || !f.intersects(area)) {return nil}
                }
                for child in page.children(node).reversed() {
                    if let result=locate(child,depth+1) {return result}
                    if left<=0 {break}
                }
                return nil
            }
            root=locate(window,0)
        }
        guard let root else {return []}
        let viewport = page.frame(root).intersection(area)
        guard !viewport.isEmpty else {self.root=nil;return []}
        // A scroll changes the absolute position of each line together.
        if let offset=shift, abs(offset)<viewport.height/3, let (node,old)=anchor {
            anchor=(node,old.offsetBy(dx:0,dy:offset))
            previousRows=previousRows.map{$0.offsetBy(dx:0,dy:offset)}.filter{$0.intersects(viewport)}
            refreshed=min(refreshed,now-0.39)
            return previousRows.map{$0.intersection(viewport)}
        }
        previousWindow=area
        anchor=nil
        var out=[CGRect]()
        var budget=750
        func visit(_ node:AXUIElement,_ depth:Int,_ paragraph:CGRect?) {
            budget -= 1
            guard budget>0,depth<32 else {return}
            let f=page.frame(node)
            guard f.width>0, f.height>0, f.intersects(viewport) else {return}
            let role=page.role(node)
            if role=="AXStaticText" {
                guard let paragraph, f.height>6 else {return}
                if anchor == nil {anchor=(node,f)}
                let string = f.height>28 ? (page.value(node,"AXValue") as? String) : nil
                let parts=Self.lines(frame:f,paragraph:paragraph,text:string,previous:out.last)
                out.append(contentsOf:parts)
                return
            }
            if ["AXTextArea","AXTextField","AXImage","AXButton","AXMenu","AXToolbar"].contains(role) {return}
            let c=page.classes(node)
            if c.contains("bg-user-message") || c.contains("text-user-message") {return}
            let area = c.contains("markdown-prose-text") || role=="AXHeading" ? f : paragraph
            for child in page.children(node) {
                visit(child,depth+1,area)
                if budget<=0 {break}
            }
        }
        visit(root,0,nil)
        refreshed=now
        if let (node,old)=anchor, page.frame(node) != old {anchor=nil;return []}
        previousRows=out.filter{$0.intersects(viewport)}.map{$0.intersection(viewport)}
        if previousRows.isEmpty {self.root=nil}
        return previousRows
    }

    // Electron exposes a single bounding rectangle for wrapped static text.
    // Infer row spacing from the paragraph box and measure only to trim the
    // last stripe. These rectangles never replace the original glyphs.
    static func lines(frame f:CGRect,paragraph:CGRect,text:String?,previous:CGRect?) -> [CGRect] {
        guard f.height>28, let text,!text.isEmpty else {return [f]}
        let count=max(1,Int((f.height/22.6).rounded()))
        guard count>1,count<240 else {return [f]}
        let paragraphCount = max(count,Int((paragraph.height/22.6).rounded()))
        let pitch = min(27,max(17,paragraph.height/CGFloat(paragraphCount)))
        let h = min(pitch,max(11,f.height-pitch*CGFloat(count-1)))
        let step = (f.height-h)/CGFloat(count-1)
        let font=CTFontCreateUIFontForLanguage(.system,pitch/1.62,nil)!
        let str=NSAttributedString(string:text,attributes:[.font:font])
        let typesetter=CTTypesetterCreateWithAttributedString(str)
        var offset=0
        var result=[CGRect]()
        for n in 0..<count {
            let y=f.minY+CGFloat(n)*step
            var x=f.minX
            if n==0,let previous, abs(previous.minY-y)<4,previous.maxX<f.maxX {x=max(x,previous.maxX)}
            let width=f.maxX-x
            guard width>0 else {continue}
            let remaining = str.length-offset
            var visibleWidth=width
            if remaining>0 {
                let length = n==count-1 ? remaining : min(remaining,CTTypesetterSuggestLineBreak(typesetter,offset,Double(width+1)))
                if length>0 {
                    let line=CTTypesetterCreateLine(typesetter,CFRange(location:offset,length:length))
                    let measured=CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
                    if n==count-1 {visibleWidth=min(width,max(6,ceil(measured)+1))}
                    offset+=length
                }
            }
            result.append(CGRect(x:x,y:y.rounded(),width:visibleWidth,height:h.rounded()))
        }
        return result
    }
}
