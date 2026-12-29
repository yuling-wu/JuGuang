import AppKit
import Combine

struct CanvasSnapshot {
    let route: CanvasRoute
    let messages: [CanvasMessage]
    let nodes: [KnowledgeNode]
    var latest: String { nodes.last(where: { $0.kind == "问答" })?.id ?? "root" }
}

final class CanvasFeed {
    let store: CanvasStore
    init(store: CanvasStore = CanvasStore(windowTitle: CanvasWindow.title, samples: CanvasComposer.samples)) { self.store = store }

    // Runs only on the session's serial worker.
    func read(force: Bool) throws -> CanvasSnapshot? {
        let route = try store.route()
        guard let messages = try store.messages(for:route,force:force) else { return nil }
        let nodes = KnowledgeTree.build(title:route.title,messages:messages)
        guard try store.route() == route else { throw ComposerError.switched }
        return CanvasSnapshot(route:route,messages:messages,nodes:nodes)
    }
}

final class CanvasSession: ObservableObject {
    @Published private(set) var snapshot: CanvasSnapshot?
    @Published private(set) var selection = "root"
    @Published private(set) var focusToken = 0
    @Published private(set) var problem = "正在读取当前对话…"
    @Published private(set) var notice = ""
    @Published private(set) var handingOff = false
    @Published private(set) var refreshing = false
    @Published var search = ""
    @Published private var drafts = [String:String]()
    private var remembered = [String:String]()
    private var timer: Timer?
    private let worker = DispatchQueue(label:"JuGuang.canvas",qos:.userInitiated)
    private var feed: CanvasFeed?
    private var reading = false
    private var generation = 0
    private var cancelled: DispatchWorkItem?
    var nodes: [KnowledgeNode] { snapshot?.nodes ?? [] }
    var selected: KnowledgeNode? { nodes.first { $0.id == selection } }
    var results: [String] {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        if term.isEmpty { return nodes.map(\.id) }
        return nodes.compactMap { node in
            node.title.localizedCaseInsensitiveContains(term) || node.body.localizedCaseInsensitiveContains(term) ? node.id : nil
        }
    }
    private var draftKey: String { (snapshot?.route.id ?? "") + "/" + selection }
    var question: String {
        get { drafts[draftKey] ?? "" }
        set {
            notice = ""
            if newValue.isEmpty { drafts.removeValue(forKey:draftKey) }
            else { drafts[draftKey] = newValue }
        }
    }

    func start() {
        guard timer == nil else { refresh(force:true); return }
        feed = CanvasFeed()
        refresh(force:true)
        let poll = Timer(timeInterval:1.5,repeats:true) { [weak self] _ in self?.refresh() }
        poll.tolerance = 0.15
        RunLoop.main.add(poll,forMode:.common)
        timer = poll
    }
    func stop(clear: Bool) {
        generation += 1
        cancelled?.cancel()
        cancelled = nil
        timer?.invalidate()
        timer = nil
        feed = nil
        reading = false
        refreshing = false
        handingOff = false
        if clear {
            snapshot = nil
            remembered.removeAll()
            drafts.removeAll()
            search = ""
            notice = ""
            problem = "正在读取当前对话…"
        }
    }

    func refresh(force:Bool = false) {
        guard let feed, !reading, !handingOff else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier:CodexPage.id).contains(where:{!$0.isTerminated}) else {
            unavailable("请先打开 Codex，再选择一段本地对话。")
            return
        }
        let stamp = generation
        let reload = force || snapshot == nil
        reading = true
        if force { refreshing = true }
        worker.async { [weak self] in
            let result = Result { try feed.read(force:reload) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == stamp else { return }
                self.reading = false
                self.refreshing = false
                switch result {
                case .success(let value):
                    if let value { self.update(value) }
                case .failure(let error): self.unavailable(error.localizedDescription)
                }
            }
        }
    }

    private func unavailable(_ reason: String) {
        if snapshot != nil { snapshot = nil; notice = ""; search = "" }
        if problem != reason { problem = reason }
    }

    func update(_ next: CanvasSnapshot) {
        let changed = next.route.id != snapshot?.route.id
        let previous = remembered[next.route.id] ?? next.latest
        let keep = next.nodes.contains { $0.id == previous }
        if changed { search = ""; notice = "" }
        snapshot = next
        selection = keep ? previous : next.latest
        remembered[next.route.id] = selection
        problem = next.nodes.isEmpty ? "等待本机保存第一条文字消息…" : ""
    }

    func select(_ id: String) {
        guard let snapshot, nodes.contains(where:{ $0.id == id }) else { return }
        selection = id
        remembered[snapshot.route.id] = id
        notice = ""
        focusToken += 1
    }
    func find(_ direction:Int) {
        let ids = results
        guard !ids.isEmpty else { return }
        let current = ids.firstIndex(of:selection) ?? (direction > 0 ? -1 : 0)
        select(ids[(current + direction + ids.count) % ids.count])
    }

    var prompt: String {
        guard let selected else { return "" }
        return KnowledgeTree.prompt(for:selected,question:question)
    }
    func copyPrompt() {
        let text = prompt
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        notice = pasteboard.setString(text,forType:.string) ? "已复制追问和节点摘录。" : "复制失败，请重试。"
    }

    func handOff() {
        guard !handingOff, let feed, let current = snapshot, selected != nil else { return }
        let text = prompt, stamp = generation, original = draftKey
        guard AXIsProcessTrusted() else {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            notice = ComposerError.permission.localizedDescription
            return
        }
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier:CodexPage.id)
                  .first(where:{!$0.isTerminated}) else {
            notice = "请先打开 Codex。"; return
        }
        handingOff = true
        notice = "正在核对主对话…"
        let token = DispatchWorkItem {}
        cancelled = token
        if !process.isActive {
            NSApp.yieldActivation(to:process)
            process.activate(options:[])
        }
        let pid = process.processIdentifier
        worker.asyncAfter(deadline:.now()+0.28) { [weak self] in
            guard !token.isCancelled else { return }
            for _ in 0..<12 {
                if token.isCancelled { return }
                if CanvasComposer.front()?.processIdentifier == pid { break }
                Thread.sleep(forTimeInterval:0.08)
            }
            let result = Result {
                try CanvasComposer.fill(text,pid:pid,route:current.route,store:feed.store,
                                        messages:current.messages,cancelled:{ token.isCancelled })
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == stamp else { return }
                self.handingOff = false
                self.cancelled = nil
                guard self.draftKey == original else { self.notice = ""; return }
                switch result {
                case .success: self.notice = "已填入 Codex，确认后按回车发送。"
                case .failure(let error): self.notice = error.localizedDescription
                }
                self.refresh()
            }
        }
    }
}
