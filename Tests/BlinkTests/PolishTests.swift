import AppKit
import XCTest
@testable import Blink

final class PolishTests: XCTestCase {
    private func matched(_ q: String, _ title: String) -> [String] {
        matchedRanges(q, in: title).map { (title as NSString).substring(with: $0) }
    }

    func testMatchedLetters() {
        XCTAssertEqual(matched("pho", "Photos"), ["Pho"])
        XCTAssertEqual(matchedRanges("code", in: "Decode Code"), [NSRange(location: 7, length: 4)], "the start of a word wins")
        XCTAssertEqual(matched("gc", "Google Chrome"), ["G", "C"])
        XCTAssertEqual(matched("chrome goo", "Google Chrome"), ["Chrome", "Goo"])
        XCTAssertEqual(matched("cafe", "Café 🎉 notes"), ["Café"])
        XCTAssertEqual(matched("notes", "🎉 Café Notes"), ["Notes"])
        XCTAssertEqual(matched("codex", "ChatGPT"), [])
        XCTAssertEqual(matched("", "Photos"), [])
        XCTAssertEqual(matched("x", ""), [])
        for q in ["🎉", "İ", " ", "a b c d", "ß"] { _ = matchedRanges(q, in: "İstanbul 🎉 Straße") }  // must not trap
    }

    func testReturnLabels() {
        func item(_ id: String, _ a: Action, _ actions: [ItemAction] = []) -> Item { Item(id: id, title: "x", icon: .symbol("circle"), action: a, actions: actions) }
        XCTAssertNil(item("a", .none).returnLabel)
        XCTAssertEqual(item("calc", .copy("4")).returnLabel, "Copy")
        XCTAssertEqual(item("web.g", .open(URL(string: "https://example.com")!)).returnLabel, "Search")
        XCTAssertEqual(item("app.x", .open(URL(fileURLWithPath: "/"))).returnLabel, "Open")
        XCTAssertEqual(item("clip.x", .run {}, [ItemAction("Paste", .run {})]).returnLabel, "Paste")
        XCTAssertEqual(item("m", .mode("m")).returnLabel, "Search")
    }

    func testSpokenRow() {
        let a = Item(id: "a", title: "Sarah", subtitle: "3m · Hi", icon: .symbol("circle"), badge: "2", action: .copy("x"))
        XCTAssertEqual(Launcher.spoken([a, a], row: 0), "Sarah, 3m · Hi, 2 unread, 1 of 2. Return: Copy")
        XCTAssertEqual(Launcher.spoken([], row: nil), "No results")
        XCTAssertEqual(Launcher.spoken([a], row: nil), "1 result")
    }

    func testVersions() {
        XCTAssertTrue(Updater.isNewer("0.10.0", than: "0.9.1"))
        XCTAssertTrue(Updater.isNewer("v1.0", than: "0.9.9"))
        XCTAssertFalse(Updater.isNewer("0.2.0", than: "0.2"))
        XCTAssertFalse(Updater.isNewer("0.2.0", than: "0.3.0"))
        XCTAssertFalse(Updater.isNewer("nonsense", than: "0.2.0"))
        let ok = #"{"tag_name":"v0.3.0","html_url":"https://github.com/jo-sip/blink/releases/tag/v0.3.0"}"#
        XCTAssertEqual(Updater.parse(Data(ok.utf8))?.version, "0.3.0")
        XCTAssertNil(Updater.parse(Data(#"{"message":"rate limited"}"#.utf8)))
        XCTAssertNil(Updater.parse(Data("<html>".utf8)))
    }

    func testUpdateChecksAreOffUnlessAskedFor() throws {
        XCTAssertFalse(Config().checkForUpdates)
        XCTAssertFalse(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).checkForUpdates)
        XCTAssertTrue(try JSONDecoder().decode(Config.self, from: Data(#"{"checkForUpdates":true}"#.utf8)).checkForUpdates)
    }

    func testClipboardLooksLessOftenWhenIdle() {
        XCTAssertEqual(ClipboardHistory.interval(idle: 1), 0.5)
        XCTAssertEqual(ClipboardHistory.interval(idle: 60), 2)
        XCTAssertEqual(ClipboardHistory.interval(idle: 3600), 2)
    }

    func testPreviewStaysOnScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)
        for l in [NSRect(x: 396, y: 400, width: 720, height: 300), NSRect(x: 0, y: 60, width: 720, height: 60),
                  NSRect(x: 780, y: 500, width: 720, height: 420)] {
            let f = PreviewPanel.frame(beside: l, on: screen)
            XCTAssertTrue(screen.contains(f), "\(f)")
            XCTAssertFalse(f.intersects(l), "\(f) covers \(l)")
        }
        let narrow = NSRect(x: 0, y: 0, width: 1024, height: 768)
        XCTAssertTrue(narrow.contains(PreviewPanel.frame(beside: NSRect(x: 152, y: 300, width: 720, height: 300), on: narrow)))
    }

    func testScriptsRunOffTheMainThreadInOrder() {
        var order: [Int] = []
        let done = expectation(description: "done")
        done.expectedFulfillmentCount = 3
        for i in 0..<3 {
            AppleScript.run({
                XCTAssertFalse(Thread.isMainThread)
                if i == 0 { usleep(50_000) }
                return AppleScript.execute(i == 1 ? "error \"no\" number 42" : "return 1 + 1")
            }) { failure in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(failure?.0, i == 1 ? 42 : nil)
                order.append(i)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(order, [0, 1, 2])
    }

    func testCopiedImageIsSavedWithoutBlocking() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("blink-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let board = NSPasteboard(name: .init("blink.test." + UUID().uuidString))
        defer { board.releaseGlobally() }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 2000, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        board.clearContents()
        board.setData(rep.tiffRepresentation!, forType: .tiff)
        let h = ClipboardHistory(url: dir.appendingPathComponent("clipboard.json"), pasteboard: board)
        let start = Date()
        h.capture(bundleID: nil, appName: "Shot")
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1)
        let saved = expectation(for: NSPredicate { _, _ in h.entries.count == 1 }, evaluatedWith: nil)
        wait(for: [saved], timeout: 10)
        XCTAssertTrue(h.entries[0].kind == .image)
        XCTAssertEqual(h.entries[0].app, "Shot")
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.entries[0].value))
        // Putting it back is quick, and works for apps that want either format.
        let again = Date()
        h.write(h.entries[0])
        XCTAssertLessThan(Date().timeIntervalSince(again), 0.1)
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            XCTAssertEqual(board.data(forType: type).flatMap(NSBitmapImageRep.init(data:))?.pixelsWide, 3000)
        }
    }
}
