import XCTest
@testable import Blink

/// Finding an app by another name ("codex" → ChatGPT), using a throwaway folder of made-up apps.
final class AliasTests: XCTestCase {
    private func provider(_ apps: [String], _ aliases: [String: [String]]) throws -> AppsProvider {
        let dir = makeTempDir()
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        for a in apps {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(a + ".app"), withIntermediateDirectories: true)
        }
        let p = AppsProvider(extraDirs: [dir.path], aliases: aliases)
        p.scanNow()
        return p
    }

    /// Titles of the made-up apps (all named "Zq…") a query finds, best first.
    private func found(_ p: AppsProvider, _ q: String) -> [String] {
        p.search(q).filter { $0.title.hasPrefix("Zq") }.sorted { $0.score > $1.score }.map(\.title)
    }

    func testFindsAnAppByItsAliasAndSaysWhy() throws {
        let p = try provider(["ZqChat"], ["ZqChat": ["wobble"]])
        XCTAssertEqual(found(p, "wobble"), ["ZqChat"])
        XCTAssertEqual(found(p, "WOB"), ["ZqChat"], "the start of an alias is enough")
        XCTAssertTrue(p.search("wobble").first { $0.title == "ZqChat" }!.subtitle.hasPrefix("“wobble” · "))
        XCTAssertFalse(p.search("zqchat").first { $0.title == "ZqChat" }!.subtitle.contains("wobble"))
        XCTAssertEqual(found(p, "wbl"), [], "scattered letters of an alias don't count")
        XCTAssertEqual(found(p, "wobbles"), [])
    }

    func testAppNamesIgnoreCaseSpacesAndExtension() throws {
        let p = try provider(["ZqOne", "ZqTwo"], ["zqone.app": [" Wobble "], "ZQTWO": ["wobble", ""]])
        XCTAssertEqual(Set(found(p, "wobble")), ["ZqOne", "ZqTwo"], "one alias can point at several apps")
    }

    func testPartOfAnAliasRanksBelowARealNameMatch() throws {
        let p = try provider(["ZqChat", "Zq Studio Wobb"], ["ZqChat": ["wobble"]])
        XCTAssertEqual(found(p, "wobb"), ["Zq Studio Wobb", "ZqChat"])
        XCTAssertEqual(found(p, "wobble"), ["ZqChat"])
    }

    func testOldConfigsGetTheDefaultsAndRemovedOnesStayRemoved() throws {
        let old = try JSONDecoder().decode(Config.self, from: Data(#"{"hotkey": "cmd+space"}"#.utf8))
        XCTAssertEqual(old.appAliases["ChatGPT"]?.contains("codex"), true)
        let none = try JSONDecoder().decode(Config.self, from: Data(#"{"appAliases": {}}"#.utf8))
        XCTAssertTrue(none.appAliases.isEmpty)
    }

    func testSettingsSplitsInstalledFromMissingApps() {
        var c = Config()
        c.appAliases = ["ZqB.app": ["x"], "zqa": ["y"], "Gone": ["z"]]
        let m = SettingsModel(config: c, plugins: [], apps: [("ZqA", ["zqa"]), ("ZqB", ["zqb"]), ("ZqC", ["zqc"])],
                              save: { _ in }, suspendHotkeys: { _ in }, clearClipboard: {}, importWorkflow: { _ in false })
        XCTAssertEqual(m.aliasedApps.installed, ["zqa", "ZqB.app"])
        XCTAssertEqual(m.aliasedApps.missing, ["Gone"])
        XCTAssertEqual(m.appsWithoutAliases, ["ZqC"])
    }
}
