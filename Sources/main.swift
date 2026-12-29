import AppKit
import SwiftUI
import Carbon.HIToolbox

private let signature: OSType = 0x4A754775
private func hotHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ data: UnsafeMutableRawPointer?) -> OSStatus {
    var hot = EventHotKeyID()
    guard let event = event, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hot) == noErr, hot.signature == signature else { return OSStatus(eventNotHandledErr) }
    let id = hot.id
    DispatchQueue.main.async {
        guard let delegate = NSApp.delegate as? Delegate else { return }
        if id == 5 && (delegate.shortcutsAllowed || delegate.canvas.isKey) { delegate.toggleCanvas(); return }
        guard delegate.shortcutsAllowed else { return }
        if id == 1 { delegate.paste() } else if id == 2 { delegate.togglePlain() } else if id == 3 { delegate.togglePage() } else if id == 4 { delegate.toggleHighlighted() }
    }
    return noErr
}

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let canvas = CanvasPanel()
    private var canvasItem: NSMenuItem!
    private var canvasHotKey: EventHotKeyRef?
    let state = Reading()
    let ruler = Ruler()
    lazy var inline = InlineFocus()
    private var pageItem: NSMenuItem!
    private var accentItem: NSMenuItem!
    private var shadeItems = [NSMenuItem]()
    private var scopeItem: NSMenuItem!
    private var accessItem: NSMenuItem!
    private var permissionCheck: Timer?
    private var keyAvailable = true
    private var handlerInstalled = false
    private var shortcutsRegistered = false
    private var codexOnly = !UserDefaults.standard.bool(forKey:"allowOutsideCodex")
    var shortcutsAllowed:Bool {
        !codexOnly || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == CodexPage.id
    }
    var window: NSWindow!
    private var status: NSStatusItem!
    private var monitor: Any?
    private var refs = [EventHotKeyRef]()
    private var heightItems = [NSMenuItem]()
    private var highlightItem: NSMenuItem!
    private var plainItem: NSMenuItem!
    private var highlightKey = "⌃⌥⇧L"
    private var previous: NSRunningApplication?
    private func register(_ key: Int, _ id: UInt32, shift: Bool = false) -> Bool {
        var ref: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(key),UInt32(controlKey | optionKey | (shift ? shiftKey : 0)),EventHotKeyID(signature:signature,id:id),GetApplicationEventTarget(),0,&ref)
        if let ref = ref { refs.append(ref) }
        return result == noErr
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        state.present = { [weak self] in self?.show() }
        state.toggleRuler = { [weak self] in self?.togglePlain() }
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:650,height:378),styleMask:[.titled,.resizable,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.title = "句光"
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView:ReaderView(state:state))
        window.setContentSize(NSSize(width:650,height:378))
        window.center()
        var eventType = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        handlerInstalled = InstallEventHandler(GetApplicationEventTarget(),hotHandler,1,&eventType,nil,nil) == noErr
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(frontChanged(_:)),
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
        applyScope()
        let prefs = UserDefaults.standard
        if let value = prefs.object(forKey:"pageBlackPercent") as? Int, InlineFocus.levels.contains(value) {
            inline.opacity = value
        }
        menus()
        inline.activityChanged = { [weak self] in
            guard let self else {return}
            self.status.button?.image = NSImage(systemSymbolName:self.inline.active ? "highlighter" : "text.viewfinder",accessibilityDescription:"句光")
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            if let s = self, s.canvas.isKey {
                let flags = event.modifierFlags.intersection([.control,.command,.option,.shift])
                if flags.isEmpty && event.keyCode == kVK_Escape { s.canvas.close(); return nil }
                if flags == .command && event.keyCode == kVK_ANSI_V {
                    NSApp.sendAction(#selector(NSText.paste(_:)),to:nil,from:nil)
                    return nil
                }
            }
            guard let s = self, s.window.isKeyWindow, event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return event }
            switch Int(event.keyCode) {
            case kVK_Escape: s.dismiss()
            case kVK_Space,kVK_RightArrow,kVK_DownArrow: s.state.move(1)
            case kVK_LeftArrow,kVK_UpArrow: s.state.move(-1)
            case kVK_ANSI_Minus: s.state.resize(-2)
            case kVK_ANSI_Equal: s.state.resize(2)
            default: return event
            }
            return nil
        }
        if CommandLine.arguments.contains("--show-reader") { show() }
        if CommandLine.arguments.contains("--show-canvas") { toggleCanvas() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool { show(); return false }
    func applicationWillTerminate(_ note:Notification) {
        canvas.close(restore:false)
        setCanvasKey(false)
        inline.stop()
        ruler.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        setShortcuts(false)
        if let m = monitor { NSEvent.removeMonitor(m) }
    }
    @objc func show() {
        canvas.close(restore:false)
        cancelPending()
        inline.stop()
        ruler.stop()
        if !NSApp.isActive { previous = NSWorkspace.shared.frontmostApplication }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc func dismiss() {
        window.orderOut(nil)
        if NSApp.isActive {
            if let app = previous, !app.isTerminated && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                app.activate(options:[])
            } else { NSApp.hide(nil) }
        }
    }
    @objc func paste() { state.paste() }
    @objc func closeActive() {
        if canvas.isKey { canvas.close() } else { dismiss() }
    }
    @objc func toggleCanvas() {
        if canvas.open && canvas.panel?.isVisible == true { canvas.close(); return }
        cancelPending()
        inline.stop()
        ruler.stop()
        window.orderOut(nil)
        canvas.show()
        setCanvasKey(true)
    }
    private func setCanvasKey(_ allowed:Bool) {
        if !allowed {
            if let key = canvasHotKey { UnregisterEventHotKey(key) }
            canvasHotKey = nil
        } else if handlerInstalled && canvasHotKey == nil {
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(kVK_ANSI_B),UInt32(controlKey | optionKey),
                                   EventHotKeyID(signature:signature,id:5),GetApplicationEventTarget(),0,&ref) == noErr {
                canvasHotKey = ref
            }
        }
    }
    func cancelPending() {
        permissionCheck?.invalidate()
        permissionCheck = nil
    }
    @objc func chooseShade(_ sender:NSMenuItem) {
        guard InlineFocus.levels.contains(sender.tag) else {return}
        inline.opacity = sender.tag
        UserDefaults.standard.set(sender.tag,forKey:"pageBlackPercent")
    }
    private func setShortcuts(_ allowed:Bool) {
        guard allowed != shortcutsRegistered else {return}
        shortcutsRegistered = allowed
        if !allowed {
            for ref in refs {UnregisterEventHotKey(ref)}
            refs.removeAll()
            return
        }
        state.clipKey = handlerInstalled && register(kVK_ANSI_J,1) ? "⌃⌥J" : "⌘V"
        state.rulerKey = handlerInstalled && register(kVK_ANSI_L,2) ? "⌃⌥L" : ""
        highlightKey = handlerInstalled && register(kVK_ANSI_L,4,shift:true) ? "⌃⌥⇧L" : ""
        keyAvailable = handlerInstalled && register(kVK_ANSI_K,3)
        let warning = "部分快捷键已占用，可点菜单栏的阅读图标操作。"
        if !keyAvailable || state.clipKey == "⌘V" || state.rulerKey.isEmpty || highlightKey.isEmpty {
            state.notice = warning
        } else if state.notice == warning {state.notice = ""}
    }
    @objc private func frontChanged(_ note:Notification) {
        let front = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let allowed = !codexOnly || front?.bundleIdentifier == CodexPage.id
        canvas.foreground(front)
        setCanvasKey(allowed || (canvas.open && front?.processIdentifier == ProcessInfo.processInfo.processIdentifier))
        setShortcuts(allowed)
        if !allowed {ruler.suspend()}
        else if ruler.enabled {ruler.update(force:true)}
        if inline.active {inline.tick()}
    }
    private func applyScope() {
        inline.fullScreen = !codexOnly
        ruler.codexOnly = codexOnly
        window.hidesOnDeactivate = codexOnly
        setCanvasKey(shortcutsAllowed || canvas.isKey)
        setShortcuts(shortcutsAllowed)
    }
    @objc func toggleScope() {
        codexOnly.toggle()
        UserDefaults.standard.set(!codexOnly,forKey:"allowOutsideCodex")
        applyScope()
    }
    @objc func toggleAccent() {inline.accent.toggle()}
    @objc func togglePage() {
        canvas.close(restore:false)
        if inline.active { inline.stop(); return }
        cancelPending()
        ruler.stop()
        dismiss()
        requestAccess { [weak self] in self?.inline.start() }
    }
    private func requestAccess(_ ready: @escaping () -> Void) {
        if AXIsProcessTrusted() { ready(); return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        if AXIsProcessTrustedWithOptions(opts) {ready();return}
        var attempts = 0
        permissionCheck = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { timer in
            attempts += 1
            if AXIsProcessTrusted() {timer.invalidate();ready()}
            else if attempts >= 120 {timer.invalidate()}
        }
    }
    @objc func toggleHighlighted() { switchRuler(.highlighted) }
    @objc func togglePlain() { switchRuler(.plain) }
    private func switchRuler(_ mode:Ruler.Mode) {
        canvas.close(restore:false)
        cancelPending()
        inline.stop()
        if !ruler.enabled { dismiss() }
        if codexOnly && ruler.mode != mode {
            requestAccess { [weak self] in self?.ruler.toggle(mode) }
        } else {
            ruler.toggle(mode)
        }
    }
    @objc func setHeight(_ sender:NSMenuItem) { ruler.height = CGFloat(sender.tag) }
    func menuWillOpen(_ menu:NSMenu) {
        canvasItem.title = (canvas.panel?.isVisible == true ? "收起知识画布" : "打开知识画布")
            + (canvasHotKey == nil && shortcutsAllowed ? "     快捷键已占用" : "     ⌃⌥B")
        for item in shadeItems {item.state = item.tag == inline.opacity ? .on : .off}
        scopeItem.state = codexOnly ? .on : .off
        accessItem.title = AXIsProcessTrusted() ? "辅助功能已授权" : "辅助功能未授权"
        pageItem.title = (inline.active ? "关闭原页逐句" : "开启原页逐句") + (keyAvailable ? "     ⌃⌥K" : "")
        accentItem.state = inline.accent ? .on : .off
        highlightItem.title = (ruler.mode == .highlighted ? "关闭高亮阅读尺" : "开启高亮阅读尺") + "     " + highlightKey
        plainItem.title = (ruler.mode == .plain ? "关闭纯亮带" : "开启纯亮带") + "     " + state.rulerKey
        for item in heightItems { item.state = Int(ruler.height) == item.tag ? .on : .off }
    }
    @discardableResult func add(_ menu:NSMenu,_ title:String,_ method:Selector,_ key:String="") -> NSMenuItem {
        let item = menu.addItem(withTitle:title,action:method,keyEquivalent:key)
        item.target = self
        return item
    }
    func menus() {
        let bar = NSMenu()
        let app = NSMenu(title:"句光")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = app
        add(app,"打开阅读窗",#selector(show),"0")
        add(app,"收起浮窗",#selector(closeActive),"w")
        add(app,"知识画布",#selector(toggleCanvas))
        app.addItem(.separator())
        app.addItem(withTitle:"退出句光",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenu(title:"阅读")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = edit
        add(edit,"切换 Codex 原页逐句",#selector(togglePage))
        add(edit,"粘贴并阅读",#selector(paste),"v")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        add(edit,"切换纯亮带",#selector(togglePlain))
        add(edit,"切换高亮阅读尺",#selector(toggleHighlighted))
        NSApp.mainMenu = bar
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName:"text.viewfinder",accessibilityDescription:"句光")
        status.button?.toolTip = "句光"
        let menu = NSMenu()
        menu.delegate = self
        canvasItem = add(menu,"打开知识画布     ⌃⌥B",#selector(toggleCanvas))
        menu.addItem(.separator())
        accessItem = menu.addItem(withTitle:"辅助功能",action:nil,keyEquivalent:"")
        scopeItem = add(menu,"仅在 Codex 中使用",#selector(toggleScope))
        pageItem = add(menu,"开启原页逐句",#selector(togglePage))
        accentItem = add(menu,"原页使用大小字",#selector(toggleAccent))
        let shade = NSMenu(title:"背景遮暗")
        let entry = menu.addItem(withTitle:"背景遮暗",action:nil,keyEquivalent:"")
        entry.submenu = shade
        for (label,level) in zip(["全黑","深暗 · 85%","阅读尺同款 · \(Ruler.shadePercent)%","半暗 · 55%","不遮暗"],InlineFocus.levels) {
            let option = add(shade,label,#selector(chooseShade(_:)))
            option.tag = level
            shadeItems.append(option)
        }
        menu.addItem(.separator())
        add(menu,"打开阅读窗",#selector(show))
        add(menu,"粘贴并阅读     " + state.clipKey,#selector(paste))
        menu.addItem(.separator())
        plainItem = add(menu,"开启纯亮带",#selector(togglePlain))
        highlightItem = add(menu,"开启高亮阅读尺",#selector(toggleHighlighted))
        for (name,value) in [("窄",32),("中",64),("宽",110)] {
            let item = add(menu,"阅读尺 · " + name,#selector(setHeight(_:)))
            item.tag = value
            heightItems.append(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle:"退出句光",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        status.menu = menu
    }
}
let app = NSApplication.shared
let delegate = Delegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
