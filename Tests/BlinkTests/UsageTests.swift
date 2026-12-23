import XCTest
@testable import Blink

/// Learning what you pick and predicting the next one.
final class UsageTests: XCTestCase {
    private var dir: URL!
    private var file: URL { dir.appendingPathComponent("usage.json") }
    /// A Wednesday, 9 am local time.
    private let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9))!

    override func setUp() { dir = makeTempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func at(days: Double = 0, hours: Double = 0) -> Date { morning.addingTimeInterval(days * 86_400 + hours * 3600) }

    func testLettersLeadToWhatYouPickWithThem() {
        let u = Usage(url: file)
        for d in 0..<3 { u.record("app.claude", query: "c", now: at(days: Double(d))) }
        for d in 0..<6 { u.record("app.chrome", query: "ch", now: at(days: Double(d), hours: 2)) }
        u.begin(now: at(days: 7))
        XCTAssertGreaterThan(u.bonus("app.chrome", query: "ch"), u.bonus("app.claude", query: "ch"), "never picked with “ch”")
        XCTAssertGreaterThan(u.bonus("app.claude", query: "c"), u.bonus("app.claude", query: "cl"), "nothing learned for “cl”")
        XCTAssertGreaterThan(u.bonus("app.chrome", query: "c"), u.bonus("app.chrome", query: "x"), "“ch” also counts for “c”")
        XCTAssertEqual(u.bonus("app.other", query: "c"), 0)
    }

    func testNewHabitsReplaceOldOnes() {
        let u = Usage(url: file)
        for d in 0..<30 { u.record("app.old", query: "s", now: at(days: Double(d))) }
        for d in 30..<44 { u.record("app.new", query: "s", now: at(days: Double(d))) }
        u.begin(now: at(days: 44))
        XCTAssertGreaterThan(u.bonus("app.new", query: "s"), u.bonus("app.old", query: "s"))
        XCTAssertGreaterThan(u.bonus("app.old", query: "s"), 0, "but it isn't forgotten")
    }

    func testTimeOfDay() {
        let u = Usage(url: file)
        for d in 0..<5 {
            u.record("app.mail", now: at(days: Double(d)))
            u.record("app.music", now: at(days: Double(d), hours: 11))
        }
        u.begin(now: at(days: 5))
        XCTAssertEqual(u.suggestions().first, "app.mail")
        u.begin(now: at(days: 5, hours: 11))
        XCTAssertEqual(u.suggestions().first, "app.music")
    }

    func testWhatFollowsWhat() {
        let u = Usage(url: file)
        for d in 0..<4 {
            u.record("app.zoom", now: at(days: Double(d)))
            u.record("app.notes", now: at(days: Double(d), hours: 0.05))
            u.record("app.maps", now: at(days: Double(d), hours: 0.5))
        }
        u.record("app.zoom", now: at(days: 5))
        u.begin(now: at(days: 5, hours: 0.02))
        XCTAssertEqual(u.suggestions().first, "app.notes")
    }

    func testTheAppYouAreInIsNotSuggested() {
        let u = Usage(url: file)
        for d in 0..<5 { u.record("app./A.app", query: "a", now: at(days: Double(d))) }
        u.record("app./B.app", query: "b", now: at(days: 4))
        u.begin(front: "/A.app", now: at(days: 5))
        XCTAssertEqual(u.suggestions(), ["app./B.app"])
        let here = u.bonus("app./A.app", query: "a")
        u.begin(front: "/B.app", now: at(days: 5))
        XCTAssertLessThan(here, u.bonus("app./A.app", query: "a"))
    }

    func testMuchUsedItemsDontWinOnAPoorMatch() {
        let u = Usage(url: file)
        for d in 0..<40 { u.record("app.chrome", query: "chr", now: at(days: Double(d) / 4)) }
        u.begin(now: at(days: 10))
        XCTAssertEqual(u.bonus("app.chrome", query: "e", score: -6), 0)
        XCTAssertGreaterThan(u.bonus("app.chrome", query: "g", score: 100), 100)
    }

    func testCountsFromOlderVersionsCarryOver() throws {
        let last = at(days: -1).timeIntervalSince1970
        try Data("{\"app.a\":{\"count\":50,\"last\":\(last)},\"app.b\":{\"count\":2,\"last\":\(last)},\"web.g\":{\"count\":9,\"last\":\(last)}}".utf8).write(to: file)
        let u = Usage(url: file)
        u.begin(now: morning)
        XCTAssertEqual(u.suggestions(), ["app.a", "app.b"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the old file is left alone")
    }

    func testRemembersAcrossLaunchesAndForgetsWhenAsked() {
        var u = Usage(url: file)
        u.record("app.a", query: "  A long query indeed", now: morning)
        u.record("calc", query: "1+1", now: morning)
        u.record("clip.1", query: "secret", now: morning)
        u.flush()
        let text = (try? String(contentsOf: dir.appendingPathComponent("history.json"), encoding: .utf8)) ?? ""
        XCTAssertTrue(text.contains("\"a long que\""), "only the first letters are kept")
        XCTAssertFalse(text.contains("secret"))
        XCTAssertFalse(text.contains("calc"))
        u = Usage(url: file)
        u.begin(now: morning)
        XCTAssertEqual(u.suggestions(), ["app.a"])
        u.reset()
        u.flush()
        XCTAssertTrue(Usage(url: file).isEmpty)
    }

    func testLongHistoryStaysBoundedAndFast() {
        let u = Usage(url: file)
        for i in 0..<(Usage.maxPicks + 500) { u.record("app.\(i % 40)", query: "ab", now: at(hours: Double(i) / 4 - 900)) }
        let start = Date()
        for _ in 0..<20 { u.begin(now: morning) }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 20, 0.02, "runs each time the launcher opens")
    }

    // MARK: In the engine

    func testPickingTeachesTheEngine() {
        let apps = FakeProvider(name: "Apps") { _ in [item("app.a", "Aaa", score: 110), item("app.b", "Abb", score: 100)] }
        let e = Engine(providers: [apps], usage: Usage(url: file), pins: tempPins())
        XCTAssertEqual(e.resultsSync("a").first?.id, "app.a")
        e.picked(item("app.b", "Abb"), query: "a")
        XCTAssertEqual(e.resultsSync("a").first?.id, "app.b")
    }

    func testACodeStaysOnTopUntilYouKeepPickingSomethingElse() {
        let apps = FakeProvider(name: "Apps") { _ in [item("app.claude", "Claude", score: 108)] }
        let web = FakeProvider(name: "Chrome", keyword: "c") { _ in [] }
        let e = Engine(providers: [apps, web], usage: Usage(url: file), pins: tempPins())
        func top() -> String? { e.resultsSync("c").first?.id }
        for _ in 0..<5 { e.picked(item("app.claude", "Claude"), query: "cl") }
        XCTAssertEqual(top(), "keyword.c", "typing past the code says nothing about the code")
        e.picked(item("app.claude", "Claude"), query: "c")
        XCTAssertEqual(top(), "keyword.c", "once could be a slip")
        e.picked(item("app.claude", "Claude"), query: "c")
        XCTAssertEqual(top(), "app.claude")
        XCTAssertTrue(e.modeProvider(for: "c") === web, "Tab still enters the scope")
        for _ in 0..<3 { e.picked(item("keyword.c", "Chrome"), query: "c") }
        XCTAssertEqual(top(), "keyword.c")
    }

    func testEmptyLauncherOnlySuggestsHarmlessThings() {
        let all = FakeProvider(name: "All") { _ in [] }
        all.favoritesResult = { $0.map { item($0, $0, score: 0) } }
        let u = Usage(url: file)
        for id in ["system.sleep", "shortcut.X", "quit./A.app"] { for _ in 0..<9 { u.record(id) } }
        u.record("app.a")
        u.record("file./tmp")
        XCTAssertEqual(Set(Engine(providers: [all], usage: u, pins: tempPins()).resultsSync("").map(\.id)), ["app.a", "file./tmp"])
    }
}
