import AppKit
import XCTest
@testable import Blink

final class FilesTests: XCTestCase {
    private var dir: URL!
    override func setUp() { dir = makeTempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func file(_ path: String, daysOld: Double = 0) throws -> String {
        let u = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: u)
        let d = Date() - daysOld * 86_400
        try FileManager.default.setAttributes([.creationDate: d, .modificationDate: d], ofItemAtPath: u.path)
        return u.path
    }

    func testRanking() throws {
        let exact = try file("invoice.pdf", daysOld: 400), new = try file("old invoices list.txt"), deep = try file("a/b/c/d/e/f/invoice.pdf", daysOld: 400)
        XCTAssertEqual(FilesProvider.ranked([deep, new, exact], ["invoice"]).first, exact, "the name itself beats a newer, longer one")
        let fresh = try file("report march.txt"), stale = try file("report april.txt", daysOld: 300)
        XCTAssertEqual(FilesProvider.ranked([stale, fresh], ["report"]), [fresh, stale], "newer first between equals")
        XCTAssertEqual(FilesProvider.ranked([deep, exact], ["invoice", "pdf"]), [exact, deep])
        XCTAssertEqual(FilesProvider.ranked([fresh], ["report"], opened: [stale]), [stale, fresh], "you opened it")
        let source = try file("budget.ts"), doc = try file("budget 2026.pdf", daysOld: 60)
        XCTAssertEqual(FilesProvider.ranked([source, doc], ["budget"]), [doc, source], "code after documents")
        XCTAssertEqual(FilesProvider.ranked(["/gone.txt"], ["gone"]), ["/gone.txt"])
    }

    func testKindsOfFile() {
        XCTAssertTrue(Spotlight.names(["invoice", "PDF"]).contains("com.adobe.pdf"))
        XCTAssertTrue(Spotlight.names(["pdf"]).contains("kMDItemFSName"), "a file can still be called that")
        XCTAssertFalse(Spotlight.names(["invoice"]).contains("ContentTypeTree"))
        XCTAssertEqual(Spotlight.notKinds(["zagreb", "Photo"]), ["zagreb"])
        XCTAssertNil(ContentsProvider.words("photos"), "a kind alone isn't worth looking inside files for")
        let shot = try! file("Screenshot 1.png")
        XCTAssertTrue(ContentsProvider.item(shot, words: ["lisbon", "screenshot"]).subtitle.hasPrefix("Contains “lisbon” · "))
    }

    func testDates() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-22T00:30:00Z")!, uk = Locale(identifier: "en_GB")
        func w(_ s: String) -> String { FilesProvider.when(ISO8601DateFormatter().date(from: s)!, now: now, calendar: cal, locale: uk) }
        XCTAssertEqual(w("2026-12-22T00:10:00Z"), "today")
        XCTAssertEqual(w("2026-12-21T23:50:00Z"), "yesterday")
        XCTAssertEqual(w("2026-12-18T12:00:00Z"), "4 days ago")
        XCTAssertEqual(w("2026-03-04T12:00:00Z"), "4 Mar")
        XCTAssertEqual(w("2024-03-04T12:00:00Z"), "Mar 2024")
        XCTAssertEqual(w("2027-01-01T12:00:00Z"), "today", "clocks can be wrong")
    }

    func testRow() throws {
        let path = try file("notes/plan.png"), it = FilesProvider.item(path)
        XCTAssertEqual(it.title, "plan.png")
        XCTAssertTrue(it.subtitle.hasSuffix("/notes · today"), it.subtitle)
        guard case .thumbnail = it.icon else { return XCTFail("pictures show themselves") }
        XCTAssertEqual(it.actions.map(\.title), ["Open", "Show in Finder", "Copy Path", "Copy File"])
        XCTAssertEqual(FilesProvider.folder(of: NSHomeDirectory() + "/a.txt"), "~")
        XCTAssertEqual(FilesProvider.folder(of: NSHomeDirectory() + "X/a.txt"), NSHomeDirectory() + "X")
    }

    func testLastRowOffersFiles() {
        let engine = Engine(providers: [CalculatorProvider(), AnswersProvider(), URLProvider(), WebFallbackProvider(engine: Config().searches.first), FilesRowProvider()])
        let rows = engine.resultsSync("music")
        XCTAssertEqual(rows.last?.id, FilesRowProvider.id)
        guard case .search(FilesProvider.scope, "music")? = rows.last?.action else { return XCTFail() }
        for q in ["12*3", "5 km in miles", "github.com", "f", "", "--"] {
            XCTAssertFalse(engine.resultsSync(q).contains { $0.id == FilesRowProvider.id }, q)
        }
    }

    func testTheLetterIsFree() {
        let engine = Engine(providers: [FilesProvider(config: FilesConfig())])
        XCTAssertNil(engine.modeProvider(for: "f"))
        XCTAssertEqual(engine.resultsSync("files").first?.title, "Files")
    }

    func testOldSettings() throws {
        let old = #"{"files":{"keyword":"f","maxResults":20,"scopes":["~/Work"]},"shortcuts":{"doc":"f","msg":"m"}}"#
        let c = try JSONDecoder().decode(Config.self, from: Data(old.utf8))
        XCTAssertEqual(c.files.scopes, ["~/Work"])
        XCTAssertEqual(c.shortcuts, ["doc": FilesProvider.scope, "msg": "m"])
    }
}
