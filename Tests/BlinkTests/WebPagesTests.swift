import AppKit
import SQLite3
import XCTest
@testable import Blink

final class WebPagesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func page(_ url: String, _ title: String, visits: Int = 3, daysAgo: Double = 1, bookmarked: Bool = false) -> WebPage {
        WebPage(url: url, title: title, visits: visits, last: now.timeIntervalSince1970 - daysAgo * 86_400, bookmarked: bookmarked)
    }
    private func index(_ pages: [WebPage]) -> WebIndex { WebIndex(pages: pages, now: now) }
    private func titles(_ i: WebIndex, _ q: String) -> [String] { i.find(q).map(\.entry.title) }

    // MARK: Matching

    func testEveryWordStartsAWordOfTitleSiteOrAddress() {
        let i = index([page("https://github.com/jo/blink/pulls", "Pull requests"), page("https://example.com/plans", "Pricing for teams")])
        XCTAssertEqual(titles(i, "github blink"), ["Pull requests"])
        XCTAssertEqual(titles(i, "pull req"), ["Pull requests"])
        XCTAssertEqual(titles(i, "teams pricing"), ["Pricing for teams"])
        XCTAssertEqual(titles(i, "pricing github"), [])
        XCTAssertEqual(titles(i, "ricing"), [])
        XCTAssertEqual(titles(i, "pr"), [], "two letters would match nearly anything")
        XCTAssertEqual(titles(i, "example.com pricing"), ["Pricing for teams"])
        XCTAssertEqual(titles(i, "com"), [], "nearly every address has it")
    }

    func testAccentsAndOtherAlphabets() {
        let i = index([page("https://a.hr/1", "Šibenik – Čuvari baštine"), page("https://b.jp/1", "東京 ガイド")])
        XCTAssertEqual(titles(i, "cuvari sib"), ["Šibenik – Čuvari baštine"])
        XCTAssertEqual(titles(i, "東京"), ["東京 ガイド"])
    }

    func testTheSiteItselfComesBeforeItsPagesAndLookalikes() {
        let i = index([page("https://github.com/", "GitHub", visits: 2), page("https://github.com/jo/blink", "jo/blink", visits: 40),
                       page("https://roms.github.io/", "Roms", visits: 5)])
        XCTAssertEqual(titles(i, "github").first, "GitHub")
        XCTAssertGreaterThanOrEqual(i.find("github")[0].score, WebIndex.clear)
    }

    func testFrontPageOfASiteYouOnlyVisitInside() {
        let pages = (1...4).map { page("https://www.forum.com/t/\($0)", "Topic \($0)", visits: 5) }
        XCTAssertEqual(index(pages).find("forum").first?.entry.page.url, "https://forum.com/")
        XCTAssertFalse(titles(index(Array(pages.prefix(2))), "forum").contains("forum.com"), "too little to go on")
    }

    func testStartOfALongSiteNameIsNoClearFit() {
        let i = index([page("https://thechessstore.com/", "Chess sets", visits: 1)])
        XCTAssertLessThan(i.find("the")[0].score, 120)
    }

    func testUsedMoreAndLatelyComesFirst() {
        let i = index([page("https://a.com/1", "Budget old", visits: 30, daysAgo: 300), page("https://b.com/1", "Budget once", visits: 1),
                       page("https://c.com/1", "Budget daily", visits: 30)])
        XCTAssertEqual(titles(i, "budget"), ["Budget daily", "Budget old", "Budget once"])
    }

    // MARK: Preparing

    func testOneRowPerAddress() {
        let i = index([page("https://www.a.com/x/?utm_source=mail", "Page", visits: 2), page("http://a.com/x#part", "Page", visits: 3),
                       page("https://a.com/x?id=2", "Other")])
        XCTAssertEqual(i.entries.count, 2)
        XCTAssertEqual(i.entries.first { $0.title == "Page" }?.page.visits, 5)
        XCTAssertNotEqual(WebIndex.key("https://a.com/#/one"), WebIndex.key("https://a.com/#/two"), "pages of an app")
    }

    func testBookmarkNameWinsAndTheTitleStillFindsIt() {
        for pages in [[page("https://a.com/x", "Quarterly Numbers"), WebPage(url: "https://a.com/x", title: "Boss sheet", bookmarked: true)],
                      [WebPage(url: "https://a.com/x", title: "Boss sheet", bookmarked: true), page("https://a.com/x", "Boss sheet")]] {
            let i = index(pages)
            XCTAssertEqual(titles(i, "boss"), ["Boss sheet"])
            XCTAssertTrue(i.entries[0].page.bookmarked)
            XCTAssertEqual(i.entries[0].page.visits, 3)
        }
        XCTAssertEqual(titles(index([page("https://a.com/x", "Quarterly Numbers"),
                                     WebPage(url: "https://a.com/x", title: "Boss sheet", bookmarked: true)]), "quarterly"), ["Boss sheet"])
    }

    func testPagesYouOnlyPassThroughAreLeftOut() {
        for url in ["https://www.google.com/search?q=cats", "https://duckduckgo.com/?q=cats", "https://accounts.google.com/v3/x", "https://a.com/login",
                    "https://a.com/oauth/authorize?x=1"] {
            XCTAssertEqual(index([page(url, "Cats")]).entries.count, 0, url)
            XCTAssertEqual(index([page(url, "Cats", bookmarked: true)]).entries.count, 1, "bookmarked: \(url)")
        }
        XCTAssertEqual(index([page("https://a.com/blog/login-design", "Cats")]).entries.count, 1)
        XCTAssertEqual(index([page("https://a.com/x", "")]).entries.count, 0, "no title, never typed")
    }

    func testCountsInTitlesAreDropped() {
        XCTAssertEqual(index([page("https://a.com/x", "(12) Inbox")]).entries[0].title, "Inbox")
        XCTAssertEqual(index([page("https://a.com/x", "(Draft) Inbox")]).entries[0].title, "(Draft) Inbox")
    }

    func testReusingPreparedPagesGivesTheSame() {
        let pages = [page("https://a.com/x", "One two"), page("https://b.com/y", "Three")]
        let first = index(pages)
        let known = Dictionary(uniqueKeysWithValues: first.entries.map { ($0.page.url, $0) })
        let again = WebIndex(pages: [pages[0], page("https://b.com/y", "Changed")], known: known, now: now)
        XCTAssertEqual(titles(again, "two"), ["One two"])
        XCTAssertEqual(titles(again, "changed"), ["Changed"])
        XCTAssertEqual(titles(again, "three"), [])
    }

    // MARK: Rows

    func testOnlyClearPagesBesideAnAppThatFits() {
        let rows = [item("app.x", "X", score: 300), item("page.a", "A", score: 170), item("page.b", "B", score: 90), item("page.c", "C", score: 160),
                    item("page.d", "D", score: 155)]
        XCTAssertEqual(WebPagesProvider.trim(rows).map(\.id), ["app.x", "page.a", "page.c"])
        let engine = Engine(providers: [FakeProvider(name: "all") { _ in rows }], usage: tempUsage(), pins: tempPins())
        XCTAssertEqual(engine.resultsSync("xxx").map(\.id), ["app.x", "page.a", "page.c"])
    }

    func testAddressesNeverReachWhatBlinkRemembers() {
        let id = WebPagesProvider.id("https://secret.example.com/x")
        XCTAssertFalse(id.contains("secret"))
        XCTAssertEqual(id, WebPagesProvider.id("https://secret.example.com/x"))
        XCTAssertNotEqual(id, WebPagesProvider.id("https://secret.example.com/y"))
        XCTAssertEqual(Usage.key(id), id, "picks still teach it")
    }

    func testWhiteIconsGetADarkTile() {
        func icon(_ color: NSColor, full: Bool = false) -> NSImage {
            NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                color.setFill()
                (full ? NSBezierPath(rect: rect) : NSBezierPath(ovalIn: rect.insetBy(dx: 4, dy: 4))).fill()
                return true
            }
        }
        XCTAssertTrue(SiteIcons.isLight(icon(.white)))
        XCTAssertFalse(SiteIcons.isLight(icon(.black)))
        XCTAssertFalse(SiteIcons.isLight(icon(.yellow)))
        XCTAssertFalse(SiteIcons.isLight(icon(.white, full: true)), "has a background of its own")
    }

    // MARK: Reading browsers

    private func database(_ path: URL, _ sql: String) {
        try! FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
    }

    private func makeHome() -> URL {
        let home = makeTempDir(), support = home.appendingPathComponent("Library/Application Support")
        let t = Date().timeIntervalSince1970 - 60
        let chrome = support.appendingPathComponent("Google/Chrome/Default")
        database(chrome.appendingPathComponent("History"), """
            CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
            INSERT INTO urls VALUES (1, 'https://chrome.example/a', 'Chromepage', 4, 1, \(Int((t + 11_644_473_600) * 1_000_000)), 0),
                (2, 'https://chrome.example/frame', 'Chromeframe', 4, 0, 1, 1), (3, 'chrome://settings', 'Chromesettings', 4, 0, 1, 0);
            """)
        database(chrome.appendingPathComponent("Favicons"), """
            CREATE TABLE icon_mapping(id INTEGER PRIMARY KEY, page_url TEXT, icon_id INTEGER);
            CREATE TABLE favicon_bitmaps(id INTEGER PRIMARY KEY, icon_id INTEGER, image_data BLOB, width INTEGER);
            INSERT INTO icon_mapping VALUES (1, 'https://chrome.example/a', 7);
            INSERT INTO favicon_bitmaps VALUES (1, 7, x'02', 32), (2, 7, x'01', 16);
            """)
        try! Data("""
            {"roots": {"bookmark_bar": {"type": "folder", "children": [{"type": "folder", "children": [
              {"type": "url", "name": "Chromemark", "url": "https://mark.example/"}, {"type": "url", "name": "Script", "url": "javascript:x"}]}]}}}
            """.utf8).write(to: chrome.appendingPathComponent("Bookmarks"))
        database(support.appendingPathComponent("Firefox/Profiles/x.default/places.sqlite"), """
            CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed INTEGER, last_visit_date INTEGER, hidden INTEGER);
            CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, title TEXT);
            INSERT INTO moz_places VALUES (1, 'https://fox.example/a', 'Foxpage', 2, 0, \(Int(t * 1_000_000)), 0), (2, 'https://fox.example/b', 'Never', 0, 0, NULL, 0);
            INSERT INTO moz_bookmarks VALUES (1, 1, 2, 'Foxmark'), (2, 2, NULL, 'Folder');
            """)
        database(home.appendingPathComponent("Library/Safari/History.db"), """
            CREATE TABLE history_items(id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER);
            CREATE TABLE history_visits(id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT);
            INSERT INTO history_items VALUES (1, 'https://safari.example/a', 2);
            INSERT INTO history_visits VALUES (1, 1, 100, 'Oldtitle'), (2, 1, \(t - 978_307_200), 'Safaripage');
            """)
        let plist: [String: Any] = ["Children": [["Children": [["URLString": "https://reading.example/", "URIDictionary": ["title": "Safarimark"]]]]]]
        try! PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            .write(to: home.appendingPathComponent("Library/Safari/Bookmarks.plist"))
        return home
    }

    private func found(_ p: WebPagesProvider) -> Set<String> { Set(p.index.entries.map(\.title)) }

    func testReadsChromeFirefoxAndSafari() throws {
        let p = WebPagesProvider(history: true, bookmarks: true, home: makeHome().path, usage: tempUsage())
        p.loadNow()
        XCTAssertEqual(found(p), ["Chromepage", "Chromemark", "Foxpage", "Foxmark", "Safaripage", "Safarimark"])
        for name in ["chromepage", "foxpage", "safaripage"] {
            XCTAssertTrue(p.search(name).first?.subtitle.hasSuffix(FilesProvider.when(Date(timeIntervalSinceNow: -60))) == true, name)
        }
        guard case .site(let key)? = p.search("chromepage").first?.icon else { return XCTFail("no icon") }
        XCTAssertTrue(key.hasSuffix("Favicons#7"))
        guard case .symbol("globe")? = p.search("foxpage").first?.icon else { return XCTFail("should be a globe") }
    }

    func testEachCanBeSwitchedOff() {
        let home = makeHome().path
        let marks = WebPagesProvider(history: false, bookmarks: true, home: home, usage: tempUsage())
        marks.loadNow()
        XCTAssertEqual(found(marks), ["Chromemark", "Foxmark", "Safarimark"])
        let visited = WebPagesProvider(history: true, bookmarks: false, home: home, usage: tempUsage())
        visited.loadNow()
        XCTAssertEqual(found(visited), ["Chromepage", "Foxpage", "Safaripage"])
    }

    func testDeletedHistoryIsGoneAndABusyBrowserIsNot() throws {
        let home = makeHome()
        let file = home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/History")
        let p = WebPagesProvider(history: true, bookmarks: true, home: home.path, usage: tempUsage())
        p.loadNow()
        let good = try Data(contentsOf: file)
        try Data("half written".utf8).write(to: file)
        p.loadNow()
        XCTAssertTrue(found(p).contains("Chromepage"), "unreadable for a moment: keep what we had")
        try good.write(to: file)
        database(file, "DELETE FROM urls")
        p.loadNow()
        XCTAssertFalse(found(p).contains("Chromepage"))
    }

    func testReadsWhileTheBrowserHoldsTheDatabaseAndCleansUp() throws {
        let home = makeHome()
        let file = home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/History")
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        let p = WebPagesProvider(history: true, bookmarks: true, home: home.path, usage: tempUsage())
        let before = try Data(contentsOf: file)
        p.loadNow()
        XCTAssertTrue(found(p).contains("Chromepage"))
        XCTAssertEqual(try Data(contentsOf: file), before)
        // Your own Blink may be reading at this very moment, so give it a second.
        let temp = FileManager.default.temporaryDirectory.path
        func left() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: temp)) ?? []).filter { $0.hasPrefix("blink-pages-") } }
        for _ in 0..<20 where !left().isEmpty { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertEqual(left(), [], "no copies left behind")
    }

    func testNoticesWhenMacOSKeepsBrowsersFilesAway() throws {
        let home = makeHome()
        XCTAssertFalse(Browser.isBlocked(home: home.path))
        let file = home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/History").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        XCTAssertTrue(Browser.isBlocked(home: home.path))
        XCTAssertFalse(Browser.isBlocked(home: makeTempDir().path), "no browsers, nothing to ask for")
    }

    func testTitlesWithWebCodes() {
        XCTAssertEqual(WebIndex.tidy("a system&#39;s &quot;impulse response&quot; &amp; more"), "a system's \"impulse response\" & more")
        XCTAssertEqual(WebIndex.tidy("It&#x2019;s&nbsp;here"), "It’s here")
        XCTAssertEqual(WebIndex.tidy("&amp;quot;"), "&quot;", "only one layer")
        for plain in ["Q&A; more", "AT&T", "&", "a & b; c", "&;", "&#;", "&#xD800;", "&#0;", "&unknown;", "R&D &"] { XCTAssertEqual(WebIndex.tidy(plain), plain) }
    }

    func testNoBrowsers() {
        let p = WebPagesProvider(history: true, bookmarks: true, home: makeTempDir().path, usage: tempUsage())
        p.loadNow()
        XCTAssertTrue(p.search("anything").isEmpty)
    }

    func testOnByDefaultAndForOlderConfigs() throws {
        let old = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        XCTAssertTrue(old.webHistory && old.bookmarks)
        let off = try JSONDecoder().decode(Config.self, from: Data("{\"webHistory\":false,\"bookmarks\":false}".utf8))
        XCTAssertFalse(off.webHistory || off.bookmarks)
        XCTAssertFalse(makeProviders(off).all.contains { $0 is WebPagesProvider })
        XCTAssertTrue(makeProviders(old).all.contains { $0 is WebPagesProvider })
    }
}
