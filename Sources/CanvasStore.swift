import Foundation
import SQLite3

struct CanvasRoute: Equatable {
    let id: String
    let title: String
}

private enum StoreError: LocalizedError {
    case unavailable, incompatible, busy, noRoute, ambiguous, changed, missing

    var errorDescription: String? {
        switch self {
        case .unavailable: return "无法读取 Codex 本地记录，请打开桌面端的本地对话。"
        case .incompatible: return "Codex 本地记录格式不兼容，已暂停同步。"
        case .busy: return "Codex 正在更新记录，稍后重试。"
        case .noRoute: return "请在 Codex 中打开一段已保存的本地对话。"
        case .ambiguous: return "检测到多个不同的 Codex 窗口或账户，暂时无法确认当前对话。"
        case .changed: return "Codex 已切换对话，正在重新同步。"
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

// Confine each instance to the canvas's serial worker. This never opens rollout
// files or consults most-recent activity to guess which conversation is visible.
final class CanvasStore {
    private let global: ReadDatabase
    private let state: ReadDatabase
    private let history: ReadDatabase
    private var lastRoute: CanvasRoute?
    private var version: (Int, Int64)?
    private var previous = [CanvasMessage]()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        global = ReadDatabase(home, ".codex-global-state.sqlite")
        state = ReadDatabase(home, "state_5.sqlite")
        history = ReadDatabase(home, "thread_history_1.sqlite")
    }

    private func currentID() throws -> String {
        var id: String?
        try global.query("SELECT value FROM settings WHERE key = 'desktop-last-route-v1'") { row in
            guard let raw = sqlite3_column_text(row, 0),
                  let value = try? JSONSerialization.jsonObject(with: Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 0)))) as? [String: Any],
                  let route = value["route"] as? String, route.hasPrefix("/local/"),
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

    func route() throws -> CanvasRoute {
        let id = try currentID()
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
        guard try currentID() == route.id else { throw StoreError.changed }
        var revision: Int64 = 0
        try history.query("PRAGMA data_version") { revision = sqlite3_column_int64($0, 0) }
        let stamp = (history.generation, revision)
        let same = !force && route == lastRoute
        if same, let version, stamp == version { return nil }
        var next = [CanvasMessage]()
        try history.query("""
            SELECT item_id, item_json, item_type FROM thread_items
            WHERE thread_id = ? AND item_type IN ('userMessage','agentMessage')
            ORDER BY rollout_ordinal
            """, id: route.id) { row in
            guard let key = sqlite3_column_text(row, 0), let data = sqlite3_column_blob(row, 1),
                  let kind = sqlite3_column_text(row, 2) else { throw StoreError.incompatible }
            let bytes = Data(bytes: data, count: Int(sqlite3_column_bytes(row, 1)))
            guard let item = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                throw StoreError.incompatible
            }
            let user = String(cString: kind) == "userMessage"
            if let text = Self.message(item, user: user) {
                next.append(CanvasMessage(id: String(cString: key), isUser: user, text: text))
            }
        }
        guard try currentID() == route.id else { throw StoreError.changed }
        version = stamp
        if same, previous.elementsEqual(next, by: { $0.id == $1.id && $0.isUser == $1.isUser && $0.text == $1.text }) {
            return nil
        }
        lastRoute = route
        previous = next
        return next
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
