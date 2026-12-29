import Foundation
import SQLite3

@main
struct CanvasStoreTests {
    static func main() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func mustFail(_ f: () throws -> Void) {
            do { try f(); fatalError("Expected a localized error") }
            catch { precondition(error is LocalizedError) }
        }
        let store = CanvasStore(home: home)
        mustFail { _ = try store.route() }
        let files = try FileManager.default.contentsOfDirectory(atPath: home.path)
        precondition(files.isEmpty)
        func write(_ file: String, _ sql: String) {
            var db: OpaquePointer?
            precondition(sqlite3_open(home.appendingPathComponent(file).path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        let settings = ".codex-global-state.sqlite", state = "state_5.sqlite", messages = "thread_history_1.sqlite"
        let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased()
        write(settings, """
            CREATE TABLE settings(scope TEXT, key TEXT, value TEXT, PRIMARY KEY(scope, key));
            INSERT INTO settings VALUES ('primary','desktop-last-route-v1','{"route":"/local/\(a)"}');
            INSERT INTO settings VALUES ('duplicate','desktop-last-route-v1','{"route":"/local/\(a)"}');
            """)
        write(state, """
            CREATE TABLE threads(id TEXT PRIMARY KEY, title TEXT, name TEXT, archived INTEGER);
            INSERT INTO threads VALUES ('\(a)', 'Initial', 'Experiment', 0), ('\(b)', 'Beta', NULL, 0);
            """)
        let first = try store.route()
        precondition(first == CanvasRoute(id: a, title: "Experiment"))
        mustFail { _ = try store.messages(for: first, force: false) }
        func row(_ id: String, _ i: Int, _ type: String, _ data: [String: Any]) throws -> String {
            let json = String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
            return "('\(id)', '\(i)', \(i), '\(type)', '\(json.replacingOccurrences(of: "'", with: "''"))')"
        }
        func q(_ i: Int, _ text: String) throws -> String {
            try row(a, i, "userMessage", ["content": [["type":"text","text":text], ["type":"image","url":"ignored"]]])
        }
        let samples = try [
            q(1, "实验条件？"),
            row(a, 2, "agentMessage", ["phase":"commentary","text":"进行中"]),
            row(a, 3, "commandExecution", ["text":"工具记录"]),
            q(4, "<send_user_message_question_reply>\n[{\"question\":\"选择\",\"answer\":\"B\"}]\n</send_user_message_question_reply>"),
            q(5, "<environment_context>ignored</environment_context>"),
            row(a, 6, "agentMessage", ["phase":"final_answer","text":"A\u{E200}visualize\u{E202}{\"path\":\"ignored\"}\u{E201}\n<oai-mem-citation>ignored</oai-mem-citation>"]),
            row(b, 1, "userMessage", ["content":[["type":"text","text":"other"]]])
        ]
        write(messages, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE thread_items(thread_id TEXT, item_id TEXT, rollout_ordinal INTEGER, item_type TEXT, item_json TEXT);
            CREATE INDEX items ON thread_items(thread_id, rollout_ordinal);
            INSERT INTO thread_items VALUES \(samples.reversed().joined(separator: ","));
            """)
        func load(_ force: Bool = false) throws -> [CanvasMessage]? {
            try store.messages(for: first, force: force)
        }
        let initial = try load()
        precondition(initial?.map(\.text) == ["实验条件？", "选择\nB", "A"])
        precondition(initial?.map(\.isUser) == [true, true, false])
        let idle = try load(), forced = try load(true)
        precondition(idle == nil && forced?.count == 3)
        write(messages, "UPDATE thread_items SET item_json=replace(item_json,'other','OTHERS') WHERE thread_id='\(b)'")
        let other = try load()
        precondition(other == nil)
        write(messages, "UPDATE thread_items SET item_json=replace(item_json,'A','Z') WHERE thread_id='\(a)' AND item_id='6'")
        let changed = try load()
        precondition(changed?.last?.text == "Z")
        write(messages, "DELETE FROM thread_items WHERE thread_id='\(a)' AND item_id='4'")
        let deleted = try load()
        precondition(deleted?.map(\.id) == ["1", "6"])
        write(settings, "UPDATE settings SET value='{\"route\":\"/local/\(b)\"}' WHERE scope='primary'")
        mustFail { _ = try store.route() }
        write(settings, "DELETE FROM settings WHERE scope='duplicate'")
        mustFail { _ = try load(true) }
        let second = try store.route()
        precondition(second == CanvasRoute(id: b, title: "Beta"))
        let switched = try store.messages(for: second, force: false)
        precondition(switched?.map(\.text) == ["OTHERS"])
        write(state, "UPDATE threads SET archived=1 WHERE id='\(b)'")
        mustFail { _ = try store.route() }
        for bad in ["null", "{}", "not json", "{\"route\":\"/cloud/\(a)\"}", "{\"route\":\"/local/invalid\"}"] {
            write(settings, "UPDATE settings SET value='\(bad)'")
            mustFail { _ = try store.route() }
        }
        write(settings, "UPDATE settings SET value='{\"route\":\"/local/\(a)\"}'")
        write(messages, """
            WITH RECURSIVE numbers(i) AS (SELECT 7 UNION ALL SELECT i+1 FROM numbers WHERE i<2006)
            INSERT INTO thread_items SELECT '\(a)', i, i, 'userMessage', '{"content":[{"type":"text","text":"长对话测试"}]}' FROM numbers
            """)
        let long = try load()
        precondition(long?.count == 2002 && long?.last?.id == "2006")
        print("Passed canvas store tests (read-only, WAL, filtering, edits, deletion, switching, ambiguity, 2,002 messages)")
    }
}
