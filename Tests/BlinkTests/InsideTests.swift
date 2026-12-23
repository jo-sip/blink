import AppKit
import XCTest
@testable import Blink

final class AnswersTests: XCTestCase {
    /// Tuesday, December 22, 2026, 19:30 in Zagreb.
    private let p = AnswersProvider(now: { ISO8601DateFormatter().date(from: "2026-12-22T18:30:00Z")! },
                                    zone: TimeZone(identifier: "Europe/Zagreb")!, locale: Locale(identifier: "en_GB"))
    private func a(_ q: String) -> String? { p.answer(q)?.text }

    func testPercent() {
        XCTAssertEqual(a("20% of 80"), "16")
        XCTAssertEqual(a("15% off 60"), "51")
        XCTAssertEqual(a("200 + 10%"), "220")
        XCTAssertEqual(a("200 - 10%"), "180")
        XCTAssertEqual(a("12.5 percent of 1,500"), "187.5")
        XCTAssertEqual(a("30 as % of 120"), "25%")
    }

    func testUnits() {
        XCTAssertEqual(a("5 km in miles"), "3.11 mi")
        XCTAssertEqual(a("5km to mi"), "3.11 mi")
        XCTAssertEqual(a("72 f in c"), "22.22°C")
        XCTAssertEqual(a("-40 c to f"), "-40°F")
        XCTAssertEqual(a("6 ft 2 in in cm"), "187.96 cm")
        XCTAssertEqual(a("6'2 in cm"), "187.96 cm")
        XCTAssertEqual(a("10 in in cm"), "25.4 cm")
        XCTAssertEqual(a("90 min in hours"), "1.5 hours")
        XCTAssertEqual(a("2 weeks in days"), "14 days")
        XCTAssertEqual(a("3 gb in mb"), "3,000 MB")
        XCTAssertEqual(a("1 mm in km"), "0.000001 km")
        XCTAssertEqual(a("2 cups in ml"), "473.18 ml")
        XCTAssertEqual(a("5,5 kg in lb"), "12.13 lb")
        XCTAssertNil(a("5 km in kg"))
        XCTAssertNil(a("5 km"))
    }

    func testTimes() {
        XCTAssertEqual(a("time in tokyo"), "03:30")
        XCTAssertEqual(p.answer("time in tokyo")?.detail, "Wednesday 23 Dec in Tokyo, 8 hours ahead of you")
        XCTAssertEqual(a("new york time"), "13:30")
        XCTAssertEqual(a("3pm london"), "16:00")
        XCTAssertEqual(a("3pm est"), "21:00")
        XCTAssertEqual(a("9:30 am in san francisco"), "18:30")
        XCTAssertEqual(a("10pm london in tokyo"), "07:00")
        XCTAssertEqual(p.answer("10pm london in tokyo")?.detail, "In Tokyo, the next day, when it’s 22:00 in London")
        XCTAssertEqual(a("12am utc"), "01:00")
        XCTAssertNil(a("13pm london"))
        XCTAssertNil(a("time in nowhere"))
    }

    func testDates() {
        XCTAssertEqual(a("days until christmas"), "3 days")
        XCTAssertEqual(a("days until march 3"), "71 days")
        XCTAssertEqual(a("days until 3 march 2027"), "71 days")
        XCTAssertEqual(a("how many days until march 3rd?"), "71 days")
        XCTAssertEqual(a("days since 2026-12-01"), "21 days")
        XCTAssertEqual(a("days until feb 29"), "434 days")
        XCTAssertEqual(a("days until dec 22"), "0 days")
        XCTAssertEqual(p.answer("45 days from now")?.text.contains("5 February 2027"), true)
        XCTAssertEqual(p.answer("3 weeks ago")?.text.contains("1 December 2026"), true)
        XCTAssertNil(a("days until 2020-01-01"))
        XCTAssertNil(a("days until feb 30"))
    }

    func testStaysOutOfTheWay() {
        for q in ["safari", "time machine", "real time", "7 days", "2 in 1", "1password", "photos of ana", "days gone", "screen time", "in design",
                  "365 days", "3 monitors", "24 hour fitness", "iphone 15 to 16", "99999999999 days from now", "% of", "5 in to"] {
            XCTAssertNil(a(q), q)
        }
    }
}

final class InsideImagesTests: XCTestCase {
    private var board: NSPasteboard!
    private var history: ClipboardHistory!
    private var dir: URL!

    override func setUp() {
        dir = makeTempDir()
        board = NSPasteboard(name: .init("blink-test-" + UUID().uuidString))
        history = ClipboardHistory(url: dir.appendingPathComponent("clipboard.json"), pasteboard: board)
    }

    override func tearDown() {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: dir)
    }

    func testReadsAndFindsWordsInImages() {
        // Real recognition is in scripts/smoke.sh: macOS takes a while to get it ready the first time.
        let boarding = "/a.png", other = "/b.png"
        history.add(.image, boarding, app: "Preview", id: "a")
        history.add(.image, other, app: "Safari", id: "b")
        history.add(.text, "nothing to see", app: "Notes")
        history.reader = { _ in [boarding: "Boarding pass\nGate closes 09:40\nZagreb to Lisbon", other: "Quarterly budget"] }
        history.startDelay = 0.1
        history.readsImages = true
        let clip = ClipboardProvider(keyword: "v", history: history)
        XCTAssertEqual(clip.search("lisbon").count, 0)
        wait(for: [expectation(for: NSPredicate { _, _ in self.history.entries.filter { $0.text != nil }.count == 2 }, evaluatedWith: nil)], timeout: 5)

        let hit = clip.search("lisbon")
        XCTAssertEqual(hit.map(\.id), ["clip.a"])
        guard hit.count == 1 else { return }
        XCTAssertEqual(hit.first?.title, "Zagreb to Lisbon", "shows the line that matched")
        XCTAssertEqual(clip.search("boarding 09:40").map(\.id), ["clip.a"], "words can be on different lines")
        XCTAssertTrue(hit[0].actions.contains { $0.title == "Copy Text" })
        XCTAssertEqual(clip.search("").first { $0.id == "clip.b" }?.title, "Quarterly budget")

        let everywhere = ClipboardImagesProvider(clip)
        XCTAssertEqual(everywhere.search("budget").map(\.id), ["clip.b"])
        XCTAssertEqual(everywhere.search("nothing").count, 0, "only images join ordinary searches")
        XCTAssertEqual(everywhere.search("zag").count, 0, "not for a few letters")

        // Copying it again keeps what was read.
        history.add(.image, boarding, app: "Preview", id: "a")
        XCTAssertNotNil(history.entries.first?.text)
    }

    func testUnreadableImagesAreNotRetriedForever() {
        history.add(.image, "/nowhere.png", app: nil, id: "x")
        var calls = 0
        history.reader = { _ in calls += 1; return [:] }
        history.startDelay = 0
        history.readsImages = true
        wait(for: [expectation(for: NSPredicate { _, _ in calls > 0 }, evaluatedWith: nil)], timeout: 5)
        history.readImages(after: 0)
        RunLoop.main.run(until: Date() + 1)
        XCTAssertEqual(calls, 1)
        XCTAssertNil(history.entries[0].text)
    }

    func testOldHistoryStillLoads() throws {
        let old = #"[{"id":"1","kind":"image","value":"/x.png","app":"Safari","date":1}]"#
        XCTAssertNil(try JSONDecoder().decode([ClipEntry].self, from: Data(old.utf8))[0].text)
    }

    func testHelperOutput() throws {
        let line = try JSONEncoder().encode(["/a \"b\".png", "one\ntwo"])
        XCTAssertEqual(ImageText.parse(line + [10] + Data("junk\n".utf8)), ["/a \"b\".png": "one\ntwo"])
    }

    func testWhatIsWorthLookingForInsideFiles() {
        XCTAssertNil(ContentsProvider.words("saf"))
        XCTAssertNil(ContentsProvider.words("12*(3+4)"))
        XCTAssertNil(ContentsProvider.words("a b c"))
        XCTAssertEqual(ContentsProvider.words("q3 budget") ?? [], ["q3", "budget"])
        XCTAssertTrue(Spotlight.contents(["a\"b*"]).contains("a\\\"b\\**"))
    }

    private final class Fake: Provider {
        let name: String, isAsync: Bool, isFallback: Bool, includeInGlobal: Bool, score: Int
        init(_ name: String, score: Int = 0, async: Bool = false, fallback: Bool = false) {
            (self.name, self.score, isAsync, isFallback, includeInGlobal) = (name, score, async, fallback, async)
        }
        func search(_ query: String) -> [Item] { [Item(id: name, title: name, icon: .symbol("circle"), score: score, action: .none)] }
    }

    func testFilesStayAwayWhenSomethingClearlyFits() {
        let inside = [Fake("clip", score: 35, fallback: true), Fake("file", async: true, fallback: true)]
        XCTAssertEqual(Engine(providers: [Fake("app", score: 300)] + inside).resultsSync("safari").map(\.id), ["app"])
        XCTAssertEqual(Engine(providers: [Fake("app", score: 80)] + inside).resultsSync("safari").map(\.id), ["app", "file", "clip"])
    }

    func testBestFilesFirst() throws {
        let a = dir.appendingPathComponent("a.txt"), b = dir.appendingPathComponent("b.txt")
        for u in [a, b] { try Data("x".utf8).write(to: u) }
        try FileManager.default.setAttributes([.modificationDate: Date() + 100], ofItemAtPath: a.path)
        let named = dir.appendingPathComponent("My Budget.txt")
        try Data("x".utf8).write(to: named)
        XCTAssertEqual(ContentsProvider.best([b.path, a.path, "/gone", named.path], ["budget"], 3), [named.path, a.path, b.path])
        XCTAssertTrue(ContentsProvider.item(a.path, words: ["budget"]).subtitle.hasPrefix("Contains “budget”"))
        XCTAssertFalse(ContentsProvider.item(named.path, words: ["budget"]).subtitle.hasPrefix("Contains"))
    }

    func testNewerSearchTakesOver() {
        let s = Spotlight(config: FilesConfig())
        var first: [String]? = ["unset"]
        let done = expectation(description: "first gave way")
        DispatchQueue.global().async { first = s.find("kMDItemFSName == \"zzqx\"", limit: 1, after: 0.4); done.fulfill() }
        usleep(100_000)
        XCTAssertNotNil(s.find("kMDItemFSName == \"zzqx\"", limit: 1))
        wait(for: [done], timeout: 5)
        XCTAssertNil(first)
    }
}
