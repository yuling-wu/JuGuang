import AppKit

// Only the empty primary composer may be filled. No global keystrokes, sends,
// clipboard reads or writes to the Codex databases are used for this operation.
enum ComposerError: LocalizedError {
    case permission, switched, unsupported, draft, verification, uncertain, rejected, unchanged
    var errorDescription: String? {
        switch self {
        case .permission: return "请在系统设置的辅助功能中允许句光，或点复制。"
        case .switched: return "窗口或对话已切换，未填入。"
        case .unsupported: return "未找到主对话输入框，请复制追问。"
        case .draft: return "输入框里已有草稿，已保留原文。"
        case .verification: return "无法核对当前对话，请复制追问。"
        case .rejected: return "Codex 未接受文字，点复制后手动粘贴。"
        case .unchanged: return "输入框仍为空，可复制追问后粘贴。"
        case .uncertain: return "请检查 Codex 输入框。未确认填入，未发送。"
        }
    }
}

enum CanvasComposer {
    static func isBlank(_ value: String?, placeholder: Bool) -> Bool {
        guard let value else { return false }
        return value.isEmpty || (placeholder && value.allSatisfy { $0.isNewline })
    }

    static func key(_ text: String) -> String {
        String(text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }).lowercased()
    }
    // The visible window must corroborate the route. An inactive side chat
    // can also contain a ProseMirror text area; check its ancestors, too.
    static func matches(_ line: String, in transcript: String) -> Bool {
        let sample = key(String(line.prefix(160)))
        return sample.count >= 10 && transcript.contains(sample)
    }
    static func front() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == CodexPage.id else { return nil }
        return app
    }
    private static func primary(_ page: CodexPage, _ window: AXUIElement)
        -> (editor: AXUIElement, scroll: AXUIElement)? {
        let rect = page.frame(window)
        var seen = Set<CFHashCode>()
        func inspect(_ item: AXUIElement) -> (AXUIElement,AXUIElement)? {
            var node = item, editor: AXUIElement?, scroll: AXUIElement?
            var composer = false
            for _ in 0..<42 {
                let classes = page.classes(node)
                if classes.contains("ProseMirror"), page.role(node) == "AXTextArea" { editor = node }
                if classes.contains(where: { $0.hasPrefix("ComposerLayoutBody-") }) { composer = true }
                if classes.contains("thread-scroll-container") { scroll = node }
                if let editor, let scroll, composer, classes.contains("group/thread-scroll-layout") {
                    return (editor,scroll)
                }
                if CFEqual(node,window) { break }
                guard let p = page.value(node,"AXParent"), CFGetTypeID(p) == AXUIElementGetTypeID() else { break }
                node = p as! AXUIElement
            }
            return nil
        }
        if let focused = page.value(page.app,"AXFocusedUIElement"),
           CFGetTypeID(focused) == AXUIElementGetTypeID(),
           let found = inspect(focused as! AXUIElement) { return found }
        // Hit-test in the Codex process, not the overlay or global desktop.
        // Match actual accessibility roles; the coordinates alone never select a target.
        for dy:CGFloat in [84, 100, 72, 120, 148] {
            for fraction:CGFloat in [0.5,0.39,0.6,0.3,0.72] {
                var item: AXUIElement?
                AXUIElementCopyElementAtPosition(page.app,Float(rect.minX+fraction*rect.width),Float(rect.maxY-dy),&item)
                guard let item, seen.insert(CFHash(item)).inserted else { continue }
                if let found = inspect(item) { return found }
            }
        }
        // A side panel or a floating window can obscure the hit-test points.
        // Visit the footer first and skip the transcript, sidebar and other
        // editors. This also handles larger font sizes and narrow windows.
        let deadline = ProcessInfo.processInfo.systemUptime + 1.8
        var budget = 1100
        func scan(_ node:AXUIElement,_ depth:Int) -> (AXUIElement,AXUIElement)? {
            guard depth < 45, budget > 0, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            budget -= 1
            let role = page.role(node)
            if role == "AXTextArea" { return inspect(node) }
            guard !["AXStaticText","AXOutline","AXButton","AXLink","AXTable","AXImage","AXMenu"].contains(role) else { return nil }
            let classes = page.classes(node)
            if classes.contains("markdown-prose-text") || classes.contains("bg-user-message") { return nil }
            let frame = page.frame(node)
            if frame.height > 0 && frame.maxY < rect.midY { return nil }
            for child in page.children(node).reversed() {
                if let found = scan(child,depth+1) { return found }
                if budget <= 0 { break }
            }
            return nil
        }
        return scan(window,0)
    }

    static func samples() throws -> [String] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:CodexPage.id)
            .first(where:{ !$0.isTerminated }) else { throw StoreError.changed }
        let page = CodexPage(app)
        guard let window = page.focusedWindow(), let main = primary(page,window) else { throw StoreError.changed }
        var lines = [String]()
        _ = visitText(page, main.scroll) { text in
            let sample = key(String(text.prefix(160)))
            if sample.count >= 10 { lines.append(sample) }
            return lines.count >= 18
        }
        guard let active = page.focusedWindow(), CFEqual(window,active) else { throw StoreError.changed }
        return lines
    }

    private static func corroborated(_ page: CodexPage, _ scroll: AXUIElement, _ messages: [CanvasMessage]) -> Bool {
        let transcript = messages.suffix(60).map{ key(String($0.text.prefix(30000))) }.joined(separator:"\n")
        return visitText(page,scroll) { matches($0,in:transcript) }
    }

    private static func visitText(_ page:CodexPage, _ scroll:AXUIElement, _ visit:(String)->Bool) -> Bool {
        var budget = 520
        let end = ProcessInfo.processInfo.systemUptime + 1.6
        func check(_ node: AXUIElement, _ depth:Int, _ inside:Bool) -> Bool {
            guard depth < 32, budget > 0, ProcessInfo.processInfo.systemUptime < end else { return false }
            budget -= 1
            let role = page.role(node)
            if ["AXTextArea","AXTextField","AXButton","AXImage","AXMenu"].contains(role) { return false }
            if role == "AXStaticText" {
                guard inside, let text = page.value(node,"AXValue") as? String else { return false }
                return visit(text)
            }
            let classes = page.classes(node)
            if classes.contains(where:{$0.hasPrefix("ComposerLayoutBody-")}) { return false }
            let prose = inside || classes.contains("markdown-prose-text") ||
                classes.contains("bg-user-message") || classes.contains("text-user-message")
            for child in page.children(node).reversed() {
                if check(child,depth+1,prose) { return true }
                if budget <= 0 { break }
            }
            return false
        }
        return check(scroll,0,false)
    }

    private static func blank(_ page:CodexPage,_ editor:AXUIElement) -> Bool {
        let children = page.children(editor)
        let placeholder = children.count == 1 && page.classes(children[0]).contains("placeholder")
        return isBlank(page.value(editor,"AXValue") as? String,placeholder:placeholder)
            && (children.isEmpty || placeholder)
    }

    static func target(pid: pid_t, route: CanvasRoute, store: CanvasStore, messages: [CanvasMessage])
        throws -> (CodexPage, AXUIElement, AXUIElement) {
        guard AXIsProcessTrusted() else { throw ComposerError.permission }
        guard let process = front(), process.processIdentifier == pid,
              try store.route() == route else { throw ComposerError.switched }
        let page = CodexPage(process)
        guard let window = page.focusedWindow(),
              let found = primary(page,window) else { throw ComposerError.unsupported }
        let editor = found.editor
        guard blank(page,editor) else { throw ComposerError.draft }
        guard corroborated(page,found.scroll,messages) else { throw ComposerError.verification }
        return (page,window,editor)
    }
    static func fill(_ prompt: String, pid: pid_t, route: CanvasRoute, store: CanvasStore,
                     messages: [CanvasMessage], cancelled: () -> Bool) throws {
        let (page,window,editor) = try target(pid:pid,route:route,store:store,messages:messages)
        func sameWindow() throws -> Bool {
            guard !cancelled(), front()?.processIdentifier == pid, let active = page.focusedWindow(),
                  CFEqual(active,window), try store.route() == route,
                  let container = page.value(editor,"AXWindow"),
                  CFGetTypeID(container) == AXUIElementGetTypeID(), CFEqual(container,window) else { return false }
            return true
        }
        guard try sameWindow() else { throw ComposerError.switched }
        if page.value(editor,"AXFocused") as? Bool != true {
            guard AXUIElementSetAttributeValue(editor,"AXFocused" as CFString,kCFBooleanTrue) == .success
                else { throw ComposerError.unsupported }
            Thread.sleep(forTimeInterval:0.08)
        }
        guard try sameWindow(), let focused = page.value(page.app,"AXFocusedUIElement"),
              CFEqual(editor,focused) else { throw ComposerError.switched }
        guard blank(page,editor) else { throw ComposerError.draft }
        // Electron can expose AXSelectedText as writable yet leave the editor
        // empty. Use a single AXValue write only on a verified blank composer.
        // Never retry writes or post a key event. A late write might be applied.
        guard !cancelled(), front()?.processIdentifier == pid else { throw ComposerError.switched }
        guard blank(page,editor) else { throw ComposerError.draft }
        let rc = AXUIElementSetAttributeValue(editor,"AXValue" as CFString,prompt as CFString)
        let expected = normalized(prompt)
        var confirmed = false
        for _ in 0..<18 {
            Thread.sleep(forTimeInterval:0.09)
            guard try sameWindow() else { throw ComposerError.uncertain }
            if let value = page.value(editor,"AXValue") as? String, normalized(value) == expected {
                if confirmed { return }
                confirmed = true
            } else { confirmed = false }
        }
        if blank(page,editor) { throw rc == .success ? ComposerError.unchanged : ComposerError.rejected }
        throw ComposerError.uncertain
    }

    private static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace && $0 != "\u{200b}" }
    }
}
