// Store.swift — the one SQLite file (schema v1, schema-v1.md). macOS's own libsqlite3, nothing else.
// ~/Library/Application Support/Sw1tcher/sw1tcher.db, mode 600, WAL, foreign keys on.
import Foundation
import CoreGraphics
import SQLite3

let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class DB {
    var h: OpaquePointer?
    let path: String
    init(path: String) throws {
        self.path = path
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard sqlite3_open_v2(path, &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw NSError(domain: "db", code: 1, userInfo: [NSLocalizedDescriptionKey: "can't open \(path)"])
        }
        chmod(path, 0o600)
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=3000;")
    }
    deinit { sqlite3_close(h) }
    var err: String { String(cString: sqlite3_errmsg(h)) }
    func exec(_ sql: String) throws {
        var e: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(h, sql, nil, nil, &e) != SQLITE_OK {
            let m = e.map { String(cString: $0) } ?? err; sqlite3_free(e)
            throw NSError(domain: "db", code: 2, userInfo: [NSLocalizedDescriptionKey: m])
        }
    }
    @discardableResult func run(_ sql: String, _ args: [Any?] = []) throws -> Int {
        let st = try prep(sql, args); defer { sqlite3_finalize(st) }
        let r = sqlite3_step(st)
        guard r == SQLITE_DONE || r == SQLITE_ROW else { throw NSError(domain: "db", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(err) — \(sql.prefix(80))"]) }
        return Int(sqlite3_changes(h))
    }
    func rows(_ sql: String, _ args: [Any?] = []) throws -> [[String: Any?]] {
        let st = try prep(sql, args); defer { sqlite3_finalize(st) }
        var out: [[String: Any?]] = []
        var rc = sqlite3_step(st)
        while rc == SQLITE_ROW {
            var r: [String: Any?] = [:]
            for i in 0..<sqlite3_column_count(st) {
                let name = String(cString: sqlite3_column_name(st, i))
                switch sqlite3_column_type(st, i) {
                case SQLITE_INTEGER: r[name] = sqlite3_column_int64(st, i)
                case SQLITE_FLOAT: r[name] = sqlite3_column_double(st, i)
                case SQLITE_TEXT: r[name] = String(cString: sqlite3_column_text(st, i))
                default: r[name] = nil as Any?
                }
            }
            out.append(r)
            rc = sqlite3_step(st)
        }
        guard rc == SQLITE_DONE else { throw NSError(domain: "db", code: 5, userInfo: [NSLocalizedDescriptionKey: "\(err) — \(sql.prefix(80))"]) }
        return out
    }
    func tx(_ f: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try f(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }
    private func prep(_ sql: String, _ args: [Any?]) throws -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &st, nil) == SQLITE_OK else { throw NSError(domain: "db", code: 4, userInfo: [NSLocalizedDescriptionKey: "\(err) — \(sql.prefix(80))"]) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case nil: sqlite3_bind_null(st, n)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            case let v as Int64: sqlite3_bind_int64(st, n, v)
            case let v as Int32: sqlite3_bind_int64(st, n, Int64(v))
            case let v as UInt32: sqlite3_bind_int64(st, n, Int64(v))
            case let v as Bool: sqlite3_bind_int64(st, n, v ? 1 : 0)
            case let v as Double: sqlite3_bind_double(st, n, v)
            case let v as CGFloat: sqlite3_bind_double(st, n, Double(v))
            case let v as String: sqlite3_bind_text(st, n, v, -1, SQLITE_TRANSIENT)
            default: sqlite3_bind_text(st, n, "\(a!)", -1, SQLITE_TRANSIENT)
            }
        }
        return st
    }
    func userVersion() -> Int { (try? rows("PRAGMA user_version").first?["user_version"] as? Int64).flatMap { $0 }.map(Int.init) ?? 0 }
}

/// One window (or tab) you switch to. Mirrors `entries` (+ the bits of `recipes` Stage 1 fills).
struct Entry {
    var id: String
    var kind: String = "window"
    var state: String = "live"
    var machine: String
    var title: String = ""
    var cleanTitle: String = ""
    var userName: String?
    var createdAt: Int64
    var closedAt: Int64?
    var lastFocused: Int64?
    var lastActivity: Int64?
    var activity: String = "unknown"      // unknown | idle | busy | finished | ask
    var unread: Bool = false
    var pinOrder: Int?
    var shrunk: Bool = false
    var archivedAt: Int64?
    var spaceId: Int?
    var desktopNum: Int?
    var frame: CGRect?
    var fullScreen: Bool = false
    var tabGroup: String?
    var icon: String?                     // 0.5.2: "emoji:🎵" | "sticker:<id>" | nil (schema v2)
    var tmuxWin: String?                  // 0.5.2: "<host>\t@<id>" = the tmux window that got the rename
    var autoName: String?                 // 0.5.2: the automatic name when it was renamed
    // live-only (not stored as columns; bindings/recipes hold the durable copies)
    var wid: CGWindowID?
    var pid: pid_t?
    var folder: String?
    var cmd: String = ""
    var chatSession: String?
    var here: Bool = true
    var displayTitle: String { (userName?.isEmpty == false ? userName! : (cleanTitle.isEmpty ? title : cleanTitle)) }
}

final class Store {
    let db: DB
    let dir: URL
    static func defaultDir() -> URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Sw1tcher") }

    init(dir: URL = Store.defaultDir(), schemaSQL: String) throws {
        self.dir = dir
        db = try DB(path: dir.appendingPathComponent("sw1tcher.db").path)
        try migrate(schemaSQL)
    }

    func migrate(_ schemaSQL: String) throws {
        let v = db.userVersion()
        if v == 0 {
            try db.tx { try db.exec(schemaSQL) }
            Log.w("store: created schema v\(db.userVersion())")
        }
        // 0.5.2: v2 = entries.icon (a fresh file is created at v2 by schema.sql)
        if db.userVersion() == 1 {
            try db.tx { try db.exec("ALTER TABLE entries ADD COLUMN icon TEXT; ALTER TABLE entries ADD COLUMN tmux_win TEXT; ALTER TABLE entries ADD COLUMN auto_name TEXT; PRAGMA user_version = 2;") }
            Log.w("store: schema v1 → v2 (icon, tmux_win, auto_name)")
        }
        // 0.5.4: chat session → its Sw1tcher name + icon (the Closed tab names a closed chat by its rename). Additive, no version bump.
        try db.exec("CREATE TABLE IF NOT EXISTS chat_names (sid TEXT PRIMARY KEY, name TEXT, icon TEXT, at INTEGER)")
    }

    // MARK: machines + settings
    func ensureMachine(_ id: String, host: String) {
        _ = try? db.run("INSERT INTO machines(id, hostname, last_seen) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET hostname=excluded.hostname, last_seen=excluded.last_seen", [id, host, nowMs()])
    }
    func setting(_ key: String) -> String? { (try? db.rows("SELECT value FROM settings WHERE key=?", [key]).first?["value"] as? String).flatMap { $0 } }
    func setSetting(_ key: String, _ jsonValue: String) {
        _ = try? db.run("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, jsonValue])
    }

    // MARK: entries
    func loadEntries() -> [Entry] {
        let rs = (try? db.rows("SELECT * FROM entries")) ?? []
        return rs.map { r in
            var e = Entry(id: r["id"] as! String, machine: Config.machineId(r["machine_id"] as? String), createdAt: (r["created_at"] as? Int64) ?? 0)
            e.kind = (r["kind"] as? String) ?? "window"; e.state = (r["state"] as? String) ?? "closed"
            e.title = (r["title"] as? String) ?? ""; e.cleanTitle = (r["clean_title"] as? String) ?? ""
            e.userName = r["user_name"] as? String; e.closedAt = r["closed_at"] as? Int64
            e.lastFocused = r["last_focused"] as? Int64; e.lastActivity = r["last_activity"] as? Int64
            e.activity = (r["activity"] as? String) ?? "unknown"; e.unread = ((r["unread"] as? Int64) ?? 0) != 0
            e.pinOrder = (r["pin_order"] as? Int64).map(Int.init); e.shrunk = ((r["shrunk"] as? Int64) ?? 0) != 0
            e.archivedAt = r["archived_at"] as? Int64
            e.spaceId = (r["space_id"] as? Int64).map(Int.init); e.desktopNum = (r["desktop_num"] as? Int64).map(Int.init)
            if let x = r["frame_x"] as? Double, let y = r["frame_y"] as? Double, let w = r["frame_w"] as? Double, let h = r["frame_h"] as? Double { e.frame = CGRect(x: x, y: y, width: w, height: h) }
            e.fullScreen = ((r["full_screen"] as? Int64) ?? 0) != 0; e.tabGroup = r["tab_group"] as? String
            e.icon = r["icon"] as? String; e.tmuxWin = r["tmux_win"] as? String; e.autoName = r["auto_name"] as? String
            return e
        }
    }
    func save(_ e: Entry) {
        let f = e.frame
        let args: [Any?] = [e.id, e.kind, e.state, e.machine, e.title, e.cleanTitle, e.userName, e.createdAt, e.closedAt, e.lastFocused, e.lastActivity,
                            e.activity, e.unread, e.pinOrder, e.shrunk, e.archivedAt, e.spaceId, e.desktopNum,
                            f.map { Double($0.minX) }, f.map { Double($0.minY) }, f.map { Double($0.width) }, f.map { Double($0.height) }, e.fullScreen, e.tabGroup, e.icon, e.tmuxWin, e.autoName]
        do {
            try db.run("""
            INSERT INTO entries(id,kind,state,machine_id,title,clean_title,user_name,created_at,closed_at,last_focused,last_activity,
              activity,unread,pin_order,shrunk,archived_at,space_id,desktop_num,frame_x,frame_y,frame_w,frame_h,full_screen,tab_group,icon,tmux_win,auto_name)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET kind=excluded.kind,state=excluded.state,machine_id=excluded.machine_id,title=excluded.title,
              clean_title=excluded.clean_title,user_name=excluded.user_name,closed_at=excluded.closed_at,last_focused=excluded.last_focused,
              last_activity=excluded.last_activity,activity=excluded.activity,unread=excluded.unread,shrunk=excluded.shrunk,
              archived_at=excluded.archived_at,space_id=excluded.space_id,desktop_num=excluded.desktop_num,frame_x=excluded.frame_x,
              frame_y=excluded.frame_y,frame_w=excluded.frame_w,frame_h=excluded.frame_h,full_screen=excluded.full_screen,tab_group=excluded.tab_group,icon=excluded.icon,tmux_win=excluded.tmux_win,auto_name=excluded.auto_name
            """, args)
        } catch { Log.w("store: save \(e.id) failed: \(error.localizedDescription)") }
    }
    /// Pins: renumbered 1..n in one transaction (unique index on pin_order).
    func savePins(_ ordered: [String]) {
        do {
            try db.tx {
                try db.run("UPDATE entries SET pin_order = NULL WHERE pin_order IS NOT NULL")
                for (i, id) in ordered.enumerated() { try db.run("UPDATE entries SET pin_order=? WHERE id=?", [i + 1, id]) }
            }
        } catch { Log.w("store: pins failed: \(error.localizedDescription)") }
    }

    // MARK: bindings, recipes, events
    @discardableResult func bind(_ entry: String, _ kind: String, _ value: String, live: Bool = true) -> Bool {
        do { try db.run("INSERT INTO bindings(entry_id,kind,value,live,updated_at) VALUES(?,?,?,?,?) ON CONFLICT(entry_id,kind,value) DO UPDATE SET live=excluded.live, updated_at=excluded.updated_at",
                        [entry, kind, value, live, nowMs()]); return true }
        catch { Log.w("store: bind \(kind) failed: \(error.localizedDescription)"); return false }
    }
    /// New run: window ids from an older Ghostty session may be reused by macOS → never trust them.
    func expireWindowID(_ value: String) { _ = try? db.run("UPDATE bindings SET live=0 WHERE kind='cgwid' AND value=?", [value]) }
    func expireWindowIDs() { _ = try? db.run("UPDATE bindings SET live=0 WHERE kind='cgwid' AND live=1") }
    func unbindLive(_ entry: String, _ kind: String) { _ = try? db.run("UPDATE bindings SET live=0, updated_at=? WHERE entry_id=? AND kind=?", [nowMs(), entry, kind]) }
    func bindings(kind: String) -> [(entry: String, value: String, live: Bool)] {
        ((try? db.rows("SELECT entry_id, value, live FROM bindings WHERE kind=?", [kind])) ?? []).map {
            ($0["entry_id"] as! String, $0["value"] as! String, (($0["live"] as? Int64) ?? 0) != 0)
        }
    }
    func saveRecipe(_ e: Entry) {
        _ = try? db.run("""
        INSERT INTO recipes(entry_id,cwd,claude_session_id,updated_at) VALUES(?,?,?,?)
        ON CONFLICT(entry_id) DO UPDATE SET cwd=COALESCE(excluded.cwd,cwd), claude_session_id=COALESCE(excluded.claude_session_id,claude_session_id), updated_at=excluded.updated_at
        """, [e.id, e.folder, e.chatSession, nowMs()])
    }
    // MARK: 0.5.4 chat names (key = "<sid>" on this Mac, "remote:<sid>" for the remote Mac's chats; older dbs: "mini:<sid>")
    func saveChatName(_ key: String, name: String?, icon: String?) {
        if (name ?? "").isEmpty && icon == nil { _ = try? db.run("DELETE FROM chat_names WHERE sid=?", [key]); return }
        _ = try? db.run("INSERT INTO chat_names(sid,name,icon,at) VALUES(?,?,?,?) ON CONFLICT(sid) DO UPDATE SET name=excluded.name, icon=excluded.icon, at=excluded.at",
                        [key, name, icon, nowMs()])
    }
    func chatNames() -> [String: (name: String, icon: String?)] {
        var m: [String: (name: String, icon: String?)] = [:]
        for r in (try? db.rows("SELECT sid, name, icon FROM chat_names")) ?? [] {
            guard let k = r["sid"] as? String else { continue }
            m[k] = ((r["name"] as? String) ?? "", r["icon"] as? String)
        }
        return m
    }

    func event(_ entry: String, _ kind: String, _ detail: String? = nil) {
        do { try db.run("INSERT INTO events(entry_id,at,kind,detail) VALUES(?,?,?,?)", [entry, nowMs(), kind, detail]) }
        catch { Log.w("store: event \(kind) failed: \(error.localizedDescription)") }
    }

    // MARK: housekeeping (daily): backup keep 7, prune closed > 30 d (unless pinned), events > 90 d
    func dailyCare() {
        let day = { () -> String in let f = DateFormatter(); f.dateFormat = "yyyyMMdd"; return f.string(from: Date()) }()
        let bdir = dir.appendingPathComponent("backups")
        try? FileManager.default.createDirectory(at: bdir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = bdir.appendingPathComponent("sw1tcher-\(day).db")
        if !FileManager.default.fileExists(atPath: target.path) {
            do { try db.run("VACUUM INTO ?", [target.path]); chmod(target.path, 0o600); Log.w("store: backup \(target.lastPathComponent)") }
            catch { Log.w("store: backup failed \(error.localizedDescription)") }
            let olds = ((try? FileManager.default.contentsOfDirectory(atPath: bdir.path)) ?? []).filter { $0.hasPrefix("sw1tcher-") }.sorted()
            for f in olds.dropLast(7) { try? FileManager.default.removeItem(at: bdir.appendingPathComponent(f)) }
        }
        let cut30 = nowMs() - 30 * 86_400_000, cut90 = nowMs() - 90 * 86_400_000
        _ = try? db.run("DELETE FROM entries WHERE state='closed' AND closed_at < ? AND pin_order IS NULL", [cut30])
        _ = try? db.run("DELETE FROM events WHERE at < ?", [cut90])
    }
}
