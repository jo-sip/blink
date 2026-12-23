import XCTest
@testable import Blink

/// Reads made-up settings pages, laid out like the ones in /System/Library/ExtensionKit/Extensions.
final class SystemSettingsTests: XCTestCase {
    private var dir: URL!

    override func setUp() { dir = makeTempDir() }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func page(_ id: String, _ name: String, attrs: [String: Any] = [:], point: String = "com.apple.Settings.extension.ui",
                      terms: [String: Any]? = nil) throws {
        let contents = dir.appendingPathComponent(id + ".appex/Contents")
        let resources = contents.appendingPathComponent("Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        var a: [String: Any] = ["allowsXAppleSystemPreferencesURLScheme": true]
        if terms != nil { a["searchTermsFileName"] = "T" }
        a.merge(attrs) { _, new in new }
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleDisplayName": name,
                                   "EXAppExtensionAttributes": ["EXExtensionPointIdentifier": point, "SettingsExtensionAttributes": a]]
        XCTAssertTrue((info as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
        if let terms { XCTAssertTrue((terms as NSDictionary).write(to: resources.appendingPathComponent("T.searchTerms"), atomically: true)) }
    }

    private func term(_ title: String, _ index: String = "", _ more: [String: Any] = [:]) -> [String: Any] {
        ["localizableStrings": [["title": title, "index": index].merging(more) { _, new in new }]]
    }

    private func provider(hasBattery: Bool = true) throws -> SystemSettingsProvider {
        try page("t.power", "PowerThing", attrs: ["representations": [
            ["predicate": "powersource.battery != YES", "sidebar-name": "ENERGY_TITLE"],
            ["predicate": "powersource.battery == YES", "sidebar-name": "BATTERY_TITLE", "sidebar-iconUTTypeIdentifier": "public.png"]]],
            terms: ["health": term("Battery Health", "capacity, longevity", ["portableOnly": 1]), "a b": term("Low Power Mode", "safety")])
        let names = dir.appendingPathComponent("t.power.appex/Contents/Resources/Localizable.strings")
        XCTAssertTrue((["ENERGY_TITLE": "Energy", "BATTERY_TITLE": "Battery"] as NSDictionary).write(to: names, atomically: true))
        try page("t.wifi", "Wi\u{2011}Fi")
        try page("t.notasetting", "Batteries", point: "something.else")
        try page("t.nolink", "Battle", attrs: ["allowsXAppleSystemPreferencesURLScheme": false])
        return SystemSettingsProvider(entries: SystemSettingsProvider.load(from: dir.path, hasBattery: hasBattery))
    }

    private func titles(_ p: SystemSettingsProvider, _ q: String) -> [String] { p.search(q).map(\.title) }

    func testFindsPagesAndWhatIsOnThem() throws {
        let p = try provider()
        XCTAssertEqual(titles(p, "batt"), ["Battery", "Battery Health"])
        XCTAssertEqual(titles(p, "battery settings").first, "Battery", "the word “settings” is optional")
        XCTAssertEqual(titles(p, "health"), ["Battery Health"])
        XCTAssertEqual(titles(p, "capacity"), ["Battery Health"], "by search term")
        XCTAssertEqual(titles(p, "battery low"), ["Low Power Mode"], "the page's name helps narrow it down")
        XCTAssertEqual(titles(p, "wifi"), ["Wi\u{2011}Fi"])
    }

    func testAndMeansAmpersand() throws {
        try page("t.privacy", "Privacy & Security", terms: ["X": term("Diagnostic & usage data"), "Y": term("Location Access Report")])
        try page("t.sound", "Sound")
        let p = SystemSettingsProvider(entries: SystemSettingsProvider.load(from: dir.path, hasBattery: true))
        for q in ["privacy and security", "privacy & security", "Privacy and Sec", "privacy an", "security and privacy", "privacy security", "privacy and security settings"] {
            XCTAssertEqual(p.search(q).first?.title, "Privacy & Security", q)
        }
        XCTAssertEqual(p.search("diagnostic and usage").first?.title, "Diagnostic & usage data")
        XCTAssertEqual(p.search("and").map(\.title), [], "“and” alone isn't a reason to show it")
        XCTAssertEqual(p.search("sound and").map(\.title), [])
    }

    func testStaysOutOfTheWay() throws {
        let p = try provider()
        XCTAssertEqual(titles(p, ""), [])
        XCTAssertEqual(titles(p, "b"), [])
        XCTAssertEqual(titles(p, "settings"), [], "System Settings itself is what you want")
        XCTAssertEqual(titles(p, "attery"), [], "only starts of words count")
        XCTAssertEqual(titles(p, "saf"), [], "three letters don't match broad search terms")
        XCTAssertLessThan(p.search("health")[0].score, 201)
    }

    func testLinksGoToTheItem() throws {
        guard case .open(let page)? = try provider().search("battery").first?.action,
              case .open(let item)? = try provider().search("low power").first?.action else { return XCTFail("should open") }
        XCTAssertEqual(page.absoluteString, "x-apple.systempreferences:t.power")
        XCTAssertEqual(item.absoluteString, "x-apple.systempreferences:t.power?a%20b")
    }

    func testDesktopMacsGetEnergyWithoutBatteryItems() throws {
        let p = try provider(hasBattery: false)
        XCTAssertEqual(titles(p, "energy"), ["Energy"])
        XCTAssertEqual(titles(p, "health"), [])
    }

    func testPagesCanBePinned() throws {
        let p = try provider()
        let id = try XCTUnwrap(p.search("health").first?.id)
        XCTAssertEqual(Pins.key(for: id), id)
        XCTAssertEqual(p.favorites([id, "app./x"]).map(\.title), ["Battery Health"])
    }

    /// Guards against a macOS update moving or renaming the pages.
    func testThisMacsPagesLoad() {
        let pages = SystemSettingsProvider.load().filter(\.isPage)
        XCTAssertGreaterThan(pages.count, 20)
        XCTAssertTrue(pages.contains { $0.id == "settings.com.apple.Focus-Settings.extension" })
    }
}
