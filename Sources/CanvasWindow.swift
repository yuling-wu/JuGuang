import AppKit

// Inspect only the focused Codex window. Embedded web views, side chats and
// conversation links in replies must never choose the main conversation.
enum CanvasWindow {
    // No permission means the user can still use saved-route sync. Once
    // trusted, fail closed while the main window or its title is in flux.
    static func title() throws -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:CodexPage.id)
            .filter { !$0.isTerminated }
        guard apps.count == 1, let app = apps.first else { throw StoreError.ambiguous }
        let page = CodexPage(app)
        guard let window = page.focusedWindow(), let web = webArea(page,window),
              let title = page.value(web,"AXTitle") as? String,
              let active = page.focusedWindow(), CFEqual(active,window) else { throw StoreError.changed }
        return title.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    private static func webArea(_ page:CodexPage, _ window:AXUIElement) -> AXUIElement? {
        var budget = 36
        func find(_ node:AXUIElement,_ depth:Int) -> AXUIElement? {
            guard budget > 0, depth < 12 else { return nil }
            budget -= 1
            let role = page.role(node)
            if role == "AXWebArea" { return node }
            guard ["AXWindow","AXGroup","AXScrollArea","AXSplitGroup","AXUnknown"].contains(role) else { return nil }
            for child in page.children(node) {
                if let web = find(child,depth+1) { return web }
                if budget == 0 { break }
            }
            return nil
        }
        return find(window,0)
    }
}
