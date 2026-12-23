import XCTest
@testable import Blink

/// Apple Shortcuts and system commands. Nothing here runs a real shortcut or touches the Mac.
final class CommandsTests: XCTestCase {
    private var dir: URL!
    override func setUp() { dir = makeTempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Stands in for /usr/bin/shortcuts.
    private func tool(_ script: String) throws -> String {
        let url = dir.appendingPathComponent("shortcuts")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private let id = "9CEAE38A-F984-4316-AD47-70A6AE4E43FE"

    func testReadsTheListOfShortcuts() {
        let e = ShortcutsProvider.parse("Lights (bedroom) (\(id))")
        XCTAssertEqual(e?.title, "Lights (bedroom)")
        XCTAssertEqual(e?.ref, id)
        XCTAssertEqual(ShortcutsProvider.parse("Lights (bedroom)")?.ref, "Lights (bedroom)", "no identifier: go by name")
        XCTAssertNil(ShortcutsProvider.parse("  "))
    }

    func testFindsShortcutsByTheStartsOfWords() {
        let p = ShortcutsProvider(entries: [.init(ref: "1", title: "Turn Off Bedroom Lights"), .init(ref: "2", title: "Pomodoro")])
        XCTAssertEqual(p.search("bed li").map(\.title), ["Turn Off Bedroom Lights"])
        XCTAssertEqual(p.search("run pomo").map(\.title), ["Pomodoro"])
        XCTAssertEqual(p.search("p").count, 0)
        XCTAssertEqual(p.search("tbl").count, 0, "scattered letters would match nearly everything")
        XCTAssertEqual(p.favorites(["shortcut.2"]).map(\.title), ["Pomodoro"])
        XCTAssertEqual(Pins.key(for: "shortcut.2"), "shortcut.2")
    }

    func testRunsWithInputClosedAndReportsFailures() throws {
        let log = dir.appendingPathComponent("log").path
        // `cat` would hang if the input were left open, as `shortcuts run` does.
        let path = try tool("""
            [ "$1" = list ] && { echo "Good (\(id))"; echo "Bad (\(UUID().uuidString))"; exit 0; }
            cat; echo "$1 $2" >> "\(log)"
            [ "$2" = "\(id)" ] || { echo "Error: It broke" >&2; exit 1; }
            """)
        let p = ShortcutsProvider(tool: path)
        p.loadNow()
        let failed = expectation(description: "failure")
        p.onFailure = { XCTAssertEqual($0, "Bad"); XCTAssertEqual($1, "It broke"); failed.fulfill() }
        for q in ["good", "bad"] {
            guard case .run(let go)? = p.search(q).first?.action else { return XCTFail("\(q) should run") }
            go()
        }
        wait(for: [failed], timeout: 10)
        let ran = expectation(for: NSPredicate { _, _ in ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").contains("run \(self.id)") }, evaluatedWith: nil)
        wait(for: [ran], timeout: 10)
    }

    // MARK: System commands

    private var done: [String] = []

    private func system() -> SystemCommandsProvider {
        SystemCommandsProvider(
            commands: SystemCommandsProvider.builtIn.map { c in
                .init(String(c.id.dropFirst(7)), c.title(), c.subtitle, c.symbol, words: c.words.map { String(decoding: $0, as: UTF8.self) }.joined(separator: " "), names: c.names.map { String(decoding: $0.lower, as: UTF8.self) }) { [self] in done.append(c.id) }
            },
            running: { ["Google Chrome", "Mail"].map { n in .init(name: n, path: "/\(n).app") { [self] in done.append("quit " + n) } } })
    }

    func testFindsSystemCommands() {
        let p = system()
        func ids(_ q: String) -> [String] { p.search(q).map(\.id) }
        XCTAssertEqual(ids("lock"), ["system.lock"])
        XCTAssertEqual(ids("sleep"), ["system.sleep"])
        XCTAssertEqual(ids("dark mode"), ["system.appearance"])
        XCTAssertEqual(ids("light"), ["system.appearance"], "whichever it is now")
        XCTAssertEqual(ids("empty"), ["system.trash"])
        XCTAssertEqual(ids("s"), [])
        XCTAssertGreaterThan(p.search("dark")[0].score, 150, "found by name whatever the title says now")
        XCTAssertLessThan(p.search("sl")[0].score, fuzzyScore(fuzzyQuery("sl"), Searchable("Slack"))!, "an app comes first")
    }

    func testQuitOnlyTheAppYouName() {
        let p = system()
        XCTAssertEqual(p.search("quit").map(\.title), ["Quit Google Chrome", "Quit Mail"])
        XCTAssertEqual(p.search("quit chr").map(\.title), ["Quit Google Chrome"])
        XCTAssertEqual(p.search("chrome").count, 0)
        guard case .run(let go)? = p.search("quit chr").first?.action else { return XCTFail("should run") }
        go()
        XCTAssertEqual(done, ["quit Google Chrome"])
    }

    func testNewSettingsDefaultToOnAndCanBeOff() throws {
        let old = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        XCTAssertTrue(old.appleShortcuts && old.systemCommands)
        let off = try JSONDecoder().decode(Config.self, from: Data("{\"appleShortcuts\":false,\"systemCommands\":false}".utf8))
        let names = makeProviders(off).all.map(\.name)
        XCTAssertFalse(names.contains("Shortcuts") || names.contains("System"))
    }
}
