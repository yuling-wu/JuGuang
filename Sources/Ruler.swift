import AppKit

final class Ruler {
    static let shadePercent = 68
    static let shadeColor = NSColor(srgbRed:0.02, green:0.04, blue:0.05, alpha:CGFloat(shadePercent)/100)
    static func overlayColor(_ opacity:CGFloat) -> NSColor {
        opacity == CGFloat(shadePercent)/100 ? shadeColor : NSColor.black.withAlphaComponent(opacity)
    }
    private lazy var panels = [makeShade(),makeShade()]
    private let marker = RulerMarker(frame:.zero)
    private lazy var markerPanel:NSPanel = {
        let p=makeShade()
        p.backgroundColor = .clear
        p.contentView = marker
        p.level = .floating
        p.canHide = false
        p.setAccessibilityElement(false)
        return p
    }()
    private let worker = DispatchQueue(label:"io.github.yuling-wu.JuGuang.rulerLayout",qos:.userInitiated)
    private var textMap:RulerTextMap?
    private var mapPID:pid_t?
    private var rows = [CGRect]()
    private var scanning = false
    private var nextScan:TimeInterval = 0
    private var timer: Timer?
    private var previous = NSPoint(x:-10000, y:-10000)
    private var previousArea = CGRect.zero
    private var scopePage:CodexPage?
    var codexOnly = true {
        didSet {if enabled {update(force:true)}}
    }
    enum Mode { case plain, highlighted }
    private(set) var mode: Mode?
    var enabled: Bool { mode != nil }
    var height: CGFloat = 64 { didSet { if enabled { update(force:true) } } }
    private func makeShade() -> NSPanel {
        let panel = NSPanel(contentRect:.zero, styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
        panel.backgroundColor = Self.shadeColor
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        return panel
    }
    static func shades(frame: NSRect, center: CGFloat, height: CGFloat) -> [NSRect] {
        let y = min(max(frame.minY,center-height/2),frame.maxY-height)
        return [NSRect(x:frame.minX, y:frame.minY, width:frame.width, height:max(0,y-frame.minY)),
                NSRect(x:frame.minX, y:y+height, width:frame.width, height:max(0,frame.maxY-y-height))]
    }
    private func clearMarker() {
        if markerPanel.isVisible {markerPanel.orderOut(nil)}
        marker.show(rows:[],strip:.zero)
        textMap=nil
        rows=[]
        mapPID=nil
        nextScan=0
    }
    private func scanIfNeeded() {
        guard let front=NSWorkspace.shared.frontmostApplication, front.bundleIdentifier==CodexPage.id else {
            if textMap != nil {clearMarker()}
            return
        }
        let now=ProcessInfo.processInfo.systemUptime
        guard !scanning,now>=nextScan else {return}
        if front.processIdentifier != mapPID {
            clearMarker()
            guard AXIsProcessTrusted() else {nextScan=now+2;return}
            mapPID=front.processIdentifier
            textMap=RulerTextMap(front)
        }
        guard let source=textMap else {return}
        scanning=true
        nextScan=now+0.045
        worker.async { [weak self] in
            let newRows = source.visibleRows()
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                self.scanning=false
                guard self.mode == .highlighted, self.textMap === source,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier==self.mapPID else {return}
                if newRows.isEmpty { self.nextScan=ProcessInfo.processInfo.systemUptime+0.22 }
                guard newRows != self.rows else {return}
                self.rows = newRows
                self.update(force:true)
            }
        }
    }
    private func mark(_ band:CGRect, on screen:CGRect) {
        guard !rows.isEmpty, let top=NSScreen.screens.first?.frame.maxY else {
            if markerPanel.isVisible {markerPanel.orderOut(nil)}
            return
        }
        let rect = CGRect(x:0,y:screen.maxY-band.maxY,width:screen.width,height:band.height)
        let local = rows.compactMap { row -> CGRect? in
            let r = row.offsetBy(dx:-screen.minX,dy:screen.maxY-top)
            return r.intersects(rect) ? r : nil
        }
        if markerPanel.frame != screen {markerPanel.setFrame(screen,display:false)}
        marker.show(rows:local,strip:rect)
        if !markerPanel.isVisible {
            markerPanel.displayIfNeeded()
            markerPanel.orderFrontRegardless()
        }
    }
    func toggle(_ requested:Mode) {
        if mode == requested {stop(); return}
        if mode == .highlighted {clearMarker()}
        mode = requested
        update(force:true)
        // Keep the same timer and shade panels when changing modes.
        guard timer == nil else {return}
        let t = Timer(timeInterval:1.0/45,repeats:true) { [weak self] _ in self?.update() }
        RunLoop.main.add(t,forMode:.common)
        timer = t
    }
    func suspend() {
        if !previousArea.isEmpty {
            panels.forEach { $0.orderOut(nil) }
            previousArea = .zero
        }
        if textMap != nil || !rows.isEmpty {clearMarker()}
        scopePage = nil
    }
    func stop() {
        guard enabled else { return }
        timer?.invalidate(); timer = nil
        suspend()
        mode = nil
    }
    // Window geometry only. The plain ruler never requests any text.
    private func targetArea(at point:CGPoint) -> CGRect? {
        guard let screen=NSScreen.screens.first(where:{$0.frame.contains(point)}) else {return nil}
        if !codexOnly {return screen.visibleFrame}
        guard let front=NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == CodexPage.id,
              let top=NSScreen.screens.first?.frame.maxY else {return nil}
        if scopePage?.pid != front.processIdentifier {scopePage=CodexPage(front)}
        guard let win=scopePage?.windowFrame(),!win.isEmpty else {return nil}
        let rect=CGRect(x:win.minX,y:top-win.maxY,width:win.width,height:win.height)
        let area=screen.visibleFrame.intersection(rect)
        guard area.contains(point),area.height>height else {return nil}
        return area
    }
    func update(force: Bool = false) {
        guard let mode else {return}
        let p = NSEvent.mouseLocation
        guard let area=targetArea(at:p) else {suspend();return}
        if mode == .highlighted {scanIfNeeded()}
        if !force && p == previous && area == previousArea {return}
        previous = p
        previousArea = area
        let frames = Self.shades(frame:area,center:p.y.rounded(),height:height)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            let gap=CGRect(x:area.minX,y:frames[0].maxY,
                           width:area.width,height:frames[1].minY-frames[0].maxY)
            if mode == .highlighted {mark(gap,on:area)}
            for (panel,frame) in zip(panels,frames) {
                if frame.height <= 0 { panel.orderOut(nil); continue }
                if frame != panel.frame { panel.setFrame(frame,display:true) }
                if !panel.isVisible { panel.orderFrontRegardless() }
            }
        }
    }
}
