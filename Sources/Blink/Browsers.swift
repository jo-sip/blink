import Foundation
import SQLite3

/// A page from a browser's history or bookmarks.
struct WebPage: Equatable {
    var url: String
    var title: String
    var visits = 0
    /// Times you typed its address yourself.
    var typed = 0
    /// When you were last there, in seconds since 1970 (0: never, or not known).
    var last: Double = 0
    var bookmarked = false
    /// In a tab right now.
    var open = false
}

/// Reads history, bookmarks and site icons from the browsers on this Mac.
///
/// Browsers keep their databases locked while they run, so each is copied (on APFS that is instant and takes no
/// space), read and deleted again straight away. Nothing is ever written to the originals.
struct Browser {
    enum Kind { case chromium, firefox, safari }
    let kind: Kind
    let history: String
    /// A file of its own, except in Firefox, which keeps bookmarks with the history.
    let bookmarks: String?
    let icons: String?

    static var home: String { ProcessInfo.processInfo.environment["BLINK_BROWSER_HOME"] ?? NSHomeDirectory() }

    /// The most pages read from one browser, newest first.
    static let most = 20_000

    /// Every profile of every browser found.
    static func all(home: String = Browser.home) -> [Browser] {
        let fm = FileManager.default
        let support = home + "/Library/Application Support/"
        func folders(in dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted().map { dir + "/" + $0 }
        }
        var out: [Browser] = []
        for name in ["Google/Chrome", "Google/Chrome Beta", "Arc/User Data", "BraveSoftware/Brave-Browser", "Microsoft Edge", "Vivaldi",
                     "Chromium", "com.operasoftware.Opera", "Dia/User Data", "net.imput.helium"] {
            // Opera and a few others keep the first profile in the folder itself.
            for dir in [support + name] + folders(in: support + name) where !dir.hasSuffix("/Guest Profile") && !dir.hasSuffix("/System Profile") {
                guard fm.fileExists(atPath: dir + "/History") || fm.fileExists(atPath: dir + "/Bookmarks") else { continue }
                out.append(Browser(kind: .chromium, history: dir + "/History", bookmarks: dir + "/Bookmarks", icons: dir + "/Favicons"))
            }
        }
        for name in ["Firefox", "zen", "LibreWolf"] {
            for dir in folders(in: support + name + "/Profiles") where fm.fileExists(atPath: dir + "/places.sqlite") {
                out.append(Browser(kind: .firefox, history: dir + "/places.sqlite", bookmarks: nil, icons: dir + "/favicons.sqlite"))
            }
        }
        let safari = home + "/Library/Safari/"
        out.append(Browser(kind: .safari, history: safari + "History.db", bookmarks: safari + "Bookmarks.plist", icons: nil))
        return out
    }

    /// macOS keeps browsers' files from other apps until you turn on Full Disk Access. It doesn't ask; reading just fails.
    static func isBlocked(home: String = Browser.home) -> Bool {
        all(home: home).contains { b in
            let fd = open(b.history, O_RDONLY)
            if fd >= 0 { close(fd) }
            return fd < 0 && (errno == EPERM || errno == EACCES)
        }
    }

    /// Changes whenever one of the files does.
    static func stamp(_ paths: [String?]) -> String {
        paths.compactMap { $0 }.flatMap { [$0, $0 + "-wal"] }.map { path in
            var s = stat()
            return stat(path, &s) == 0 ? "\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec).\(s.st_size)" : "-"
        }.joined(separator: " ")
    }

    // MARK: Pages

    /// nil: couldn't be read just now (a browser was in the middle of writing), so keep what you had.
    func readHistory() -> [WebPage]? {
        let sql: String, since: Double, unit: Double
        switch kind {
        case .chromium:  // microseconds since 1601
            sql = "SELECT url, title, visit_count, typed_count, last_visit_time FROM urls WHERE hidden = 0 AND url LIKE 'http%' ORDER BY 5 DESC"
            (since, unit) = (-11_644_473_600, 1_000_000)
        case .firefox:
            sql = "SELECT url, IFNULL(title, ''), visit_count, typed, IFNULL(last_visit_date, 0) FROM moz_places "
                + "WHERE hidden = 0 AND visit_count > 0 AND url LIKE 'http%' ORDER BY 5 DESC"
            (since, unit) = (0, 1_000_000)
        case .safari:  // seconds since 2001; the title comes from the latest visit
            sql = "SELECT i.url, IFNULL(v.title, ''), i.visit_count, 0, MAX(v.visit_time) FROM history_items i "
                + "JOIN history_visits v ON v.history_item = i.id WHERE i.url LIKE 'http%' GROUP BY i.id ORDER BY 5 DESC"
            (since, unit) = (978_307_200, 1)
        }
        var out: [WebPage] = []
        let ok = Browser.each(history, sql + " LIMIT \(Browser.most)") { row in
            out.append(WebPage(url: row.text(0), title: row.text(1), visits: row.int(2), typed: row.int(3),
                               last: sqlite3_column_double(row.st, 4) / unit + since))
        }
        return ok ? out : nil
    }

    func readBookmarks() -> [WebPage]? {
        var out: [WebPage] = []
        func add(_ url: String?, _ title: String?) {
            guard let url, url.hasPrefix("http") else { return }
            out.append(WebPage(url: url, title: title ?? "", bookmarked: true))
        }
        switch kind {
        case .chromium:
            guard let bookmarks, let d = FileManager.default.contents(atPath: bookmarks) else { return [] }
            guard let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let roots = json["roots"] as? [String: Any] else { return nil }
            func walk(_ node: Any?) {
                guard let node = node as? [String: Any] else { return }
                if node["type"] as? String == "url" { add(node["url"] as? String, node["name"] as? String) }
                (node["children"] as? [Any])?.forEach(walk)
            }
            roots.keys.sorted().forEach { walk(roots[$0]) }
        case .firefox:
            let ok = Browser.each(history, "SELECT p.url, COALESCE(b.title, p.title, '') FROM moz_bookmarks b JOIN moz_places p ON p.id = b.fk WHERE b.type = 1") {
                add($0.text(0), $0.text(1))
            }
            if !ok { return nil }
        case .safari:
            guard let bookmarks, let d = FileManager.default.contents(atPath: bookmarks) else { return [] }
            guard let plist = try? PropertyListSerialization.propertyList(from: d, format: nil) else { return nil }
            func walk(_ node: Any?) {
                guard let node = node as? [String: Any] else { return }
                add(node["URLString"] as? String, (node["URIDictionary"] as? [String: Any])?["title"] as? String)
                (node["Children"] as? [Any])?.forEach(walk)
            }
            walk(plist)
        }
        return out
    }

    /// Which icon each page has, and the pictures.
    func readIcons() -> (pages: [String: Int], pictures: [Int: Data])? {
        guard let icons, FileManager.default.fileExists(atPath: icons) else { return ([:], [:]) }
        let pages: String, pictures: String
        switch kind {
        case .chromium:
            pages = "SELECT page_url, icon_id FROM icon_mapping"
            pictures = "SELECT icon_id, image_data FROM favicon_bitmaps WHERE width <= 64 AND length(image_data) < 40000 ORDER BY width"
        case .firefox:
            pages = "SELECT p.page_url, t.icon_id FROM moz_pages_w_icons p JOIN moz_icons_to_pages t ON t.page_id = p.id JOIN moz_icons i ON i.id = t.icon_id "
                + "WHERE i.width <= 64 ORDER BY i.width"
            pictures = "SELECT id, data FROM moz_icons WHERE width <= 64 AND length(data) < 40000"
        case .safari: return ([:], [:])
        }
        var byPage: [String: Int] = [:], data: [Int: Data] = [:]
        // Bigger ones come last and replace smaller ones.
        let ok = Browser.each(icons, [(pages, { byPage[$0.text(0)] = $0.int(1) }),
                                      (pictures, { row in row.data(1).map { data[row.int(0)] = $0 } })])
        return ok ? (byPage, data) : nil
    }

    // MARK: Databases

    struct Row {
        let st: OpaquePointer
        func text(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(st, i)) }
        func data(_ i: Int32) -> Data? {
            let n = Int(sqlite3_column_bytes(st, i))
            return n == 0 ? nil : sqlite3_column_blob(st, i).map { Data(bytes: $0, count: n) }
        }
    }

    private static func each(_ path: String, _ sql: String, _ body: @escaping (Row) -> Void) -> Bool { each(path, [(sql, body)]) }

    /// Runs the queries on a copy of the database. False if anything went wrong; a missing file is just empty.
    private static func each(_ path: String, _ queries: [(sql: String, body: (Row) -> Void)]) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return true }
        let dir = fm.temporaryDirectory.appendingPathComponent("blink-pages-" + UUID().uuidString)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return false }
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("db").path
        guard (try? fm.copyItem(atPath: path, toPath: copy)) != nil else { return false }
        // What the browser hasn't put into the main file yet, or is in the middle of changing.
        for part in ["-wal", "-journal"] { try? fm.copyItem(atPath: path + part, toPath: copy + part) }

        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(copy, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db = handle else { return false }
        for q in queries {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, q.sql, -1, &st, nil) == SQLITE_OK, let s = st else { return false }
            defer { sqlite3_finalize(s) }
            var step = sqlite3_step(s)
            while step == SQLITE_ROW {
                q.body(Row(st: s))
                step = sqlite3_step(s)
            }
            guard step == SQLITE_DONE else { return false }
        }
        return true
    }
}
