import Foundation
import SQLite3

struct CanvasRoute: Equatable {
    let id: String
    let title: String
    enum Identity { case standard, confirmed }
    var identity: Identity = .standard
    var status: String {
        switch identity {
        case .standard: return "本机同步"
        case .confirmed: return "已核对 ID · " + id.suffix(6)
        }
    }
}

enum StoreError: LocalizedError {
    case unavailable, incompatible, busy, noRoute, ambiguous, changed, missing, duplicateTitle

    var errorDescription: String? {
        switch self {
        case .unavailable: return "无法读取 Codex 本地记录，请打开桌面端的本地对话。"
        case .incompatible: return "Codex 本地记录格式不兼容，已暂停同步。"
        case .busy: return "Codex 正在更新记录，稍后重试。"
        case .noRoute: return "请在 Codex 中打开一段已保存的本地对话。"
        case .ambiguous: return "检测到多个不同的 Codex 窗口或账户，暂时无法确认当前对话。"
        case .changed: return "Codex 已切换对话，正在重新同步。"
        case .duplicateTitle: return "同名对话的 ID 尚未确认，正在重新核对主页面。"
        case .missing: return "这段对话尚未保存到本机，或已归档。"
        }
    }
}

// A connection stays open for data_version comparisons but no read transaction
// survives a call. Use the normal SQLite WAL reader, never immutable=1.
private final class ReadDatabase {
    let file: URL
    private var db: OpaquePointer?
    private var inode: UInt64?
    private(set) var generation = 0

    init(_ home: URL, _ name: String) { file = home.appendingPathComponent(name) }
    deinit { if let db { sqlite3_close_v2(db) } }

    private func connection() throws -> OpaquePointer {
        let info = try? FileManager.default.attributesOfItem(atPath: file.path)
        guard let current = (info?[.systemFileNumber] as? NSNumber)?.uint64Value else {
            throw StoreError.unavailable
        }
        if let db, inode == current { return db }
        if let db { sqlite3_close_v2(db) }
        db = nil
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            throw StoreError.unavailable
        }
        sqlite3_busy_timeout(handle, 120)
        db = handle
        inode = current
        generation += 1
        return handle
    }

    private func check(_ status: Int32) throws {
        switch status {
        case SQLITE_OK, SQLITE_DONE: return
        case SQLITE_BUSY, SQLITE_LOCKED: throw StoreError.busy
        case SQLITE_CANTOPEN, SQLITE_PERM, SQLITE_IOERR: throw StoreError.unavailable
        default: throw StoreError.incompatible
        }
    }

    func query(_ sql: String, id: String? = nil, row: (OpaquePointer) throws -> Void) throws {
        let connection = try connection()
        var ptr: OpaquePointer?
        try check(sqlite3_prepare_v2(connection, sql, -1, &ptr, nil))
        guard let ptr else { throw StoreError.incompatible }
        defer { sqlite3_finalize(ptr) }
        if let id {
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            try check(sqlite3_bind_text(ptr, 1, id, -1, copy))
        }
        while true {
            let status = sqlite3_step(ptr)
            if status != SQLITE_ROW { try check(status); return }
            try row(ptr)
        }
    }
}

// Confine all reads to the canvas worker. Never infer identity from recency.
final class CanvasStore {
    private let home: URL
    private let global: ReadDatabase
    private let state: ReadDatabase
    private let history: ReadDatabase
    private let windowTitle: () throws -> String?
    private let samples: () throws -> [String]
    private var lastRoute: CanvasRoute?
    private var version: (Int, Int64)?
    private var previous = [CanvasMessage]()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"),
         windowTitle: @escaping () throws -> String? = { nil },
         samples: @escaping () throws -> [String] = { [] }) {
        self.home = home
        self.samples = samples
        self.windowTitle = windowTitle
        global = ReadDatabase(home, ".codex-global-state.sqlite")
        state = ReadDatabase(home, "state_5.sqlite")
        history = ReadDatabase(home, "thread_history_1.sqlite")
    }

    private func savedID() throws -> String {
        var id: String?
        try global.query("SELECT value FROM settings WHERE key = 'desktop-last-route-v1'") { row in
            guard let raw = sqlite3_column_text(row, 0),
                  let value = try? JSONSerialization.jsonObject(
                      with: Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 0))), options: .fragmentsAllowed),
                  let route = (value as? String) ?? ((value as? [String: Any])?["route"] as? String),
                  route.hasPrefix("/local/"),
                  let uuid = UUID(uuidString: String(route.dropFirst("/local/".count))) else {
                throw StoreError.noRoute
            }
            let candidate = uuid.uuidString.lowercased()
            if let id, id != candidate { throw StoreError.ambiguous }
            id = candidate
        }
        guard let id else { throw StoreError.noRoute }
        return id
    }

    // The saved UUID is authoritative for database access. Window evidence
    // handles delayed route persistence. Never follow links in a conversation.
    func route() throws -> CanvasRoute {
        let saved = try savedID()
        guard let title = try windowTitle() else { return try lookup(saved) }
        guard !title.isEmpty, !["Codex", "ChatGPT", "新对话", "新聊天", "New chat", "New thread"].contains(title)
            else { throw StoreError.noRoute }
        var candidates = [String]()
        try state.query("""
            SELECT id FROM threads WHERE archived = 0
              AND COALESCE(NULLIF(trim(name), ''), trim(title)) = ? LIMIT 13
            """, id:title) { row in
            guard let raw = sqlite3_column_text(row,0),
                  let uuid = UUID(uuidString:String(cString:raw)) else { throw StoreError.incompatible }
            candidates.append(uuid.uuidString.lowercased())
        }
        guard let first = candidates.first else { throw StoreError.missing }
        if candidates.count == 1 { return CanvasRoute(id:first,title:title) }
        let selected = try resolve(candidates, saved:saved)
        guard try windowTitle() == title, try savedID() == saved else { throw StoreError.changed }
        return CanvasRoute(id:selected,title:title,identity:.confirmed)
    }

    // Same-name threads can be forks sharing most of their text. Only a
    // sample unique to one UUID can corroborate a switch. Conflicting samples
    // indicate a transition. Never choose based on timestamps or row order.
    private func resolve(_ ids:[String], saved:String) throws -> String {
        guard ids.count <= 12 else { throw StoreError.duplicateTitle }
        let lines = Set(try samples().filter { $0.count >= 10 })
        guard !lines.isEmpty else { throw StoreError.duplicateTitle }
        var owners = [String:Set<String>]()
        // Check the route ID first, then exclude shared text in other threads.
        let order = ids.contains(saved) ? [saved] + ids.filter { $0 != saved } : ids
        for id in order {
            func compare(_ text:String) {
                let key = CanvasComposer.key(String(text.prefix(12000)))
                for line in lines where key.contains(line) { owners[line,default:[]].insert(id) }
            }
            try history.query("""
                SELECT item_json, item_type FROM thread_items
                WHERE thread_id = ? AND item_type IN ('userMessage','agentMessage')
                ORDER BY rollout_ordinal DESC LIMIT 40
                """, id:id) { row in
                guard let raw = sqlite3_column_blob(row,0), let type = sqlite3_column_text(row,1),
                      sqlite3_column_bytes(row,0) < 262144 else { return }
                let data = Data(bytes:raw,count:Int(sqlite3_column_bytes(row,0)))
                guard let item = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                      let text = Self.message(item,user:String(cString:type)=="userMessage") else { return }
                compare(text)
            }
            // A paginated projection may only contain the first few turns.
            // Look for missing anchors in public messages, never tool results.
            if lines.contains(where: { owners[$0]?.contains(id) != true }) {
                try recentText(id,compare)
            }
        }
        let matches = Set(owners.values.compactMap { $0.count == 1 ? $0.first : nil })
        guard matches.count == 1, let verified = matches.first else { throw StoreError.duplicateTitle }
        return verified
    }

    private func recentText(_ id:String, _ compare:(String)->Void) throws {
        var path: String?
        // Older schema versions might not have a session path.
        guard (try? state.query("SELECT rollout_path FROM threads WHERE id=? AND archived=0",id:id) { row in
            if let raw = sqlite3_column_text(row,0) { path = String(cString:raw) }
        }) != nil, let path else { return }
        let url = URL(fileURLWithPath:path).standardizedFileURL
        let root = home.appendingPathComponent("sessions").standardizedFileURL
        let name = url.deletingPathExtension().lastPathComponent
        guard url.pathExtension == "jsonl", name.hasPrefix("rollout-"),
              let range = name.range(of:"-"+id),
              url.path.hasPrefix(root.path+"/"), url.resolvingSymlinksInPath().path == url.path,
              (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true else { return }
        let suffix = name[range.upperBound...]
        guard suffix.isEmpty || (suffix.first == "_" && UUID(uuidString:String(suffix.dropFirst())) != nil),
              let file = try? FileHandle(forReadingFrom:url) else { return }
        defer { try? file.close() }
        let limit = 1536 * 1024
        guard let end = try? file.seekToEnd() else { return }
        let start = end > limit ? end - UInt64(limit) : 0
        try file.seek(toOffset:start)
        guard let data = try file.read(upToCount:limit) else { return }
        for row in data.split(separator:10).dropFirst(start == 0 ? 0 : 1) {
            guard row.count < 262144, row.prefix(180).range(of:Data("response_item".utf8)) != nil,
                  let entry = try? JSONSerialization.jsonObject(with:Data(row)) as? [String:Any],
                  entry["type"] as? String == "response_item", let payload = entry["payload"] as? [String:Any],
                  payload["type"] as? String == "message", let role = payload["role"] as? String,
                  role == "user" || (role == "assistant" && payload["phase"] as? String == "final_answer"),
                  let parts = payload["content"] as? [[String:Any]] else { continue }
            for part in parts where part["type"] as? String == (role == "user" ? "input_text" : "output_text") {
                guard let text = part["text"] as? String else { continue }
                let user = role == "user"
                let item:[String:Any] = user ? ["content":[["type":"text","text":text]]] :
                    ["phase":"final_answer","text":text]
                if let display = Self.message(item,user:user) { compare(display) }
            }
        }
    }

    private func lookup(_ id: String) throws -> CanvasRoute {
        var title: String?
        try state.query("SELECT name, title FROM threads WHERE id = ? AND archived = 0", id: id) { row in
            for i in [Int32(0), 1] {
                if let text = sqlite3_column_text(row, i) {
                    let value = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { title = value; break }
                }
            }
            if title == nil { title = "未命名对话" }
        }
        guard let title else { throw StoreError.missing }
        return CanvasRoute(id: id, title: title)
    }

    // PRAGMA data_version is per connection and changes even for same-size edits.
    // Compare only displayed messages when unrelated threads or tools write.
    func messages(for route: CanvasRoute, force: Bool) throws -> [CanvasMessage]? {
        guard try self.route() == route else { throw StoreError.changed }
        var revision: Int64 = 0
        try history.query("PRAGMA data_version") { revision = sqlite3_column_int64($0, 0) }
        let stamp = (history.generation, revision)
        let same = !force && route == lastRoute
        if same, let version, stamp == version { return nil }
        var next = [CanvasMessage]()
        try history.query("""
            SELECT item_id, item_json, item_type FROM thread_items
            WHERE thread_id = ? AND (
                item_type IN ('userMessage','agentMessage')
                OR CASE WHEN item_type='functionCallOutput' AND json_valid(item_json) THEN
                    json_extract(item_json,'$.namespace')='codex_app'
                    AND json_extract(item_json,'$.kind')='delegation'
                    AND json_extract(item_json,'$.name') IN ('create_thread','send_message_to_thread')
                ELSE 0 END
            )
            ORDER BY rollout_ordinal
            """, id: route.id) { row in
            guard let key = sqlite3_column_text(row, 0), let data = sqlite3_column_blob(row, 1),
                  let kind = sqlite3_column_text(row, 2) else { throw StoreError.incompatible }
            let bytes = Data(bytes: data, count: Int(sqlite3_column_bytes(row, 1)))
            guard let item = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                throw StoreError.incompatible
            }
            let type = String(cString: kind)
            // Only the message delivered into this conversation. Do not read
            // the source conversation or display its ID or any tool results.
            if type == "functionCallOutput" {
                if let output = item["output"] as? String, let prompt = Self.incoming(output) {
                    next.append(CanvasMessage(id:String(cString:key), isUser:true, text:prompt, forwarded:true))
                }
                return
            }
            let user = type == "userMessage"
            if let text = Self.message(item, user: user) {
                next.append(CanvasMessage(id: String(cString: key), isUser: user, text: text))
            }
        }
        guard try self.route() == route else { throw StoreError.changed }
        version = stamp
        if same, previous == next {
            return nil
        }
        lastRoute = route
        previous = next
        return next
    }

    private static func incoming(_ envelope: String) -> String? {
        let text = envelope.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.hasPrefix("<codex_delegation>"), text.hasSuffix("</codex_delegation>"),
              let start = text.range(of:"<input>"), let end = text.range(of:"</input>",options:.backwards),
              start.upperBound <= end.lowerBound else { return nil }
        let content = text[start.upperBound..<end.lowerBound]
        guard !content.contains("<") else { return nil }
        let prompt = String(content)
            .replacingOccurrences(of:"&lt;",with:"<").replacingOccurrences(of:"&gt;",with:">")
            .replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&apos;",with:"'")
            .replacingOccurrences(of:"&amp;",with:"&").trimmingCharacters(in:.whitespacesAndNewlines)
        return prompt.isEmpty ? nil : prompt
    }

    private static func message(_ item: [String: Any], user: Bool) -> String? {
        var text: String
        if user {
            guard let parts = item["content"] as? [[String: Any]] else { return nil }
            text = parts.compactMap { part -> String? in
                part["type"] as? String == "text" ? part["text"] as? String : nil
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = "send_user_message_question_reply"
            if text.hasPrefix("<\(tag)>") {
                guard text.hasSuffix("</\(tag)>") else { return nil }
                let json = text.dropFirst(tag.count + 2).dropLast(tag.count + 3)
                guard let replies = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return nil }
                text = replies.compactMap { reply -> String? in
                    guard let answer = reply["answer"] as? String else { return nil }
                    if let question = reply["question"] as? String { return question + "\n" + answer }
                    return answer
                }.joined(separator: "\n")
            }
            if ["<environment_context>", "<permissions instructions>", "<app-context>", "<skills_instructions>",
                "<subagent_notification>", "<turn_aborted>", "<untrusted_input>", "# AGENTS.md instructions for "]
                .contains(where: text.hasPrefix) { return nil }
        } else {
            guard let phase = item["phase"] as? String, ["final_answer", "finalAnswer", "final"].contains(phase),
                  let answer = item["text"] as? String else { return nil }
            text = answer
        }
        if text.contains("\u{E200}") {
            text = text.replacingOccurrences(of: "\u{E200}[^\u{E201}]*\u{E201}", with: "", options: .regularExpression)
        }
        if text.contains("<oai-mem-citation>") {
            text = text.replacingOccurrences(of: "(?s)<oai-mem-citation>.*?</oai-mem-citation>", with: "", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
