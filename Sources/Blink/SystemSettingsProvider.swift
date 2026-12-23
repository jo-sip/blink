import AppKit
import IOKit.ps

/// System Settings pages ("Battery") and the things on them ("Battery Health"), found in every search.
/// Names and search terms come from the pages themselves, the same lists System Settings searches, so they
/// match this macOS version and your language.
final class SystemSettingsProvider: Provider {
    let name = "System Settings"

    struct Entry {
        let id: String
        let title: String
        let subtitle: String
        let url: URL
        let icon: Icon
        let isPage: Bool
        let key: Searchable
        let titleWords: [[UInt8]]
        /// Other words it can be found by.
        let extraWords: [[UInt8]]
        /// For things on a page: the page's own name, so "keyboard brightness" works.
        let pageWords: [[UInt8]]
        /// "Privacy & Security" is typed "privacy and security" too.
        var hasAmpersand: Bool { title.contains("&") }
    }

    /// The name as you'd type it out.
    static func spelled(_ s: String) -> String { 
        s.replacingOccurrences(of: " & ", with: " and ").replacingOccurrences(of: "&", with: " and ")
    }

    /// Loaded once; a settings change makes a new provider but the pages stay the same. Main thread only.
    private static var shared: [Entry]?
    private static var loading = false
    private var entries: [Entry]

    init() { entries = SystemSettingsProvider.shared ?? [] }

    /// For tests.
    init(entries: [Entry]) { self.entries = entries }

    /// Reads the pages in the background the first time (about a tenth of a second).
    func refresh() {
        guard entries.isEmpty, !SystemSettingsProvider.loading else { return }
        if let shared = SystemSettingsProvider.shared { entries = shared; return }
        SystemSettingsProvider.loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = SystemSettingsProvider.load()
            DispatchQueue.main.async {
                SystemSettingsProvider.loading = false
                SystemSettingsProvider.shared = found
                self.entries = found
            }
        }
    }

    func loadNow() { entries = SystemSettingsProvider.load() }

    // MARK: Reading the pages

    static let pagesDir = "/System/Library/ExtensionKit/Extensions"

    /// Pages that only appear with certain hardware or accounts, or that aren't really pages.
    private static let skipped: Set<String> = [
        "com.apple.HeadphoneSettings", "com.apple.FollowUpSettings.FollowUpSettingsExtension",
        "com.apple.ClassKit-Settings.extension", "com.apple.Classroom-Settings.extension",
        "com.apple.CD-DVD-Settings.extension",
    ]

    /// Everyday words for pages that come without search terms of their own.
    private static let extra: [String: String] = [
        "com.apple.Focus-Settings.extension": "do not disturb dnd mode",
        "com.apple.Battery-Settings.extension": "power energy saver",
        "com.apple.Displays-Settings.extension": "monitor screen resolution",
        "com.apple.Wallpaper-Settings.extension": "background desktop picture screen saver",
        "com.apple.Notifications-Settings.extension": "alerts banners",
        "com.apple.wifi-settings-extension": "internet wireless network",
        "com.apple.Desktop-Settings.extension": "hot corners stage manager mission control widgets windows",
        "com.apple.Trackpad-Settings.extension": "gestures scrolling tap to click",
        "com.apple.Mouse-Settings.extension": "scrolling pointer tracking",
        "com.apple.Software-Update-Settings.extension": "update macos upgrade",
        "com.apple.Time-Machine-Settings.extension": "backup",
        "com.apple.ControlCenter-Settings.extension": "control center",
        "com.apple.settings.Storage": "disk space",
        "com.apple.Touch-ID-Settings.extension": "fingerprint login",
        "com.apple.Localization-Settings.extension": "locale",
        "com.apple.systempreferences.AppleIDSettings": "icloud id",
    ]

    static func load(from dir: String = pagesDir, hasBattery: Bool = SystemSettingsProvider.hasBattery) -> [Entry] {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".appex") }.sorted()
        return files.flatMap { file -> [Entry] in
            let path = dir + "/" + file
            guard let bundle = Bundle(path: path), let id = bundle.bundleIdentifier, !skipped.contains(id),
                  let ext = bundle.infoDictionary?["EXAppExtensionAttributes"] as? [String: Any],
                  ext["EXExtensionPointIdentifier"] as? String == "com.apple.Settings.extension.ui",
                  let attrs = ext["SettingsExtensionAttributes"] as? [String: Any],
                  attrs["allowsXAppleSystemPreferencesURLScheme"] as? Bool == true,
                  let url = URL(string: "x-apple.systempreferences:" + id) else { return [] }

            var title = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] ?? bundle.localizedInfoDictionary?["CFBundleName"]
                ?? bundle.infoDictionary?["CFBundleDisplayName"] ?? bundle.infoDictionary?["CFBundleName"]) as? String ?? ""
            var icon = Icon.file(path)
            // One page is "Battery" on laptops and "Energy" on desktops.
            let power = "powersource.battery \(hasBattery ? "==" : "!=") YES"
            if let rep = (attrs["representations"] as? [[String: Any]])?.first(where: { $0["predicate"] as? String == power }) {
                if let key = rep["sidebar-name"] as? String { title = bundle.localizedString(forKey: key, value: title, table: nil) }
                if let type = rep["sidebar-iconUTTypeIdentifier"] as? String { icon = .type(type) }
            }
            guard !title.isEmpty else { return [] }

            let pageWords = words(title)
            var out = [Entry(id: "settings." + id, title: title, subtitle: "System Settings", url: url, icon: icon, isPage: true,
                             key: Searchable(spelled(title)),
                             titleWords: pageWords + [Array(pageWords.joined())],  // "Wi-Fi" is typed "wifi" too
                             extraWords: words(extra[id] ?? ""), pageWords: [])]

            guard let table = attrs["searchTermsFileName"] as? String,
                  let file = bundle.path(forResource: table, ofType: "searchTerms"),
                  let terms = NSDictionary(contentsOfFile: file) as? [String: [String: Any]] else { return out }
            var seen: Set<String> = [title]
            for (anchor, group) in terms.sorted(by: { $0.key < $1.key }) {
                guard let enc = anchor.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))),
                      let link = URL(string: url.absoluteString + "?" + enc) else { continue }
                for term in group["localizableStrings"] as? [[String: Any]] ?? [] {
                    if (term[hasBattery ? "desktopOnly" : "portableOnly"] as? NSNumber)?.boolValue == true { continue }
                    guard let t = term["title"] as? String, !t.isEmpty, seen.insert(t).inserted else { continue }
                    out.append(Entry(id: "settings.\(id)?\(anchor)#\(t)", title: t, subtitle: "System Settings → " + title, url: link,
                                     icon: icon, isPage: false, key: Searchable(spelled(t)), titleWords: words(t),
                                     extraWords: words(term["index"] as? String ?? ""), pageWords: pageWords))
                }
            }
            return out
        }
    }

    private static func words(_ s: String) -> [[UInt8]] { MessagesProvider.words(s).map { Array($0.utf8) } }

    static let hasBattery: Bool = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return list.contains { source in
            let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return d?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()

    // MARK: Searching

    private static let and = Array("and".utf8)

    /// Every typed word must start a word of the entry. Loose letter-skipping would match far too many of these.
    /// Pages score like apps, just below one with the same name; things on a page stay below apps and pages.
    static func score(_ q: [[UInt8]], raw: [UInt8], _ e: Entry) -> Int? {
        var inTitle = 0, own = 0
        for w in q {
            if q.count > 1, e.hasAmpersand, SystemSettingsProvider.and.starts(with: w) {
                inTitle += 1  // not `own`: "and" by itself says nothing about the entry
            } else if e.titleWords.contains(where: { $0.starts(with: w) }) {
                inTitle += 1
                own += 1
            } else if e.extraWords.contains(where: { $0.starts(with: w) }) {
                own += 1
            } else if !e.pageWords.contains(where: { $0.starts(with: w) }) {
                return nil
            }
        }
        guard own > 0 else { return nil }  // only the page's name matched: the page itself is enough
        if e.isPage {
            if inTitle == q.count { return max((fuzzyScore(raw, e.key) ?? 0) - 15, 60) }
            return inTitle > 0 ? 90 : 55
        }
        if e.key.lower == raw { return 200 }
        // Accessibility has hundreds of entries, so on a near tie the other pages' go first.
        let crowd = e.id.hasPrefix("settings.com.apple.Accessibility") ? 10 : 0
        if inTitle == q.count { return 70 - min(e.key.lower.count / 4, 15) - crowd }
        // Search terms are broad ("saf" starts "safety"), so they need more letters.
        return raw.count >= 4 ? 40 - crowd : nil
    }

    func search(_ query: String) -> [Item] {
        // "battery settings" means the same as "battery".
        let q = MessagesProvider.words(SystemSettingsProvider.spelled(query)).filter { $0 != "settings" && $0 != "setting" }.map { Array($0.utf8) }
        let letters = q.reduce(0) { $0 + $1.count }
        guard letters >= 2 else { return [] }
        let raw = Array(q.joined(separator: [32]))
        var hits: [(entry: Entry, score: Int, rank: Int)] = []
        for e in entries where e.isPage || letters >= 3 {
            if let s = SystemSettingsProvider.score(q, raw: raw, e) { hits.append((e, s, s + Usage.shared.bonus(e.id, query: query, score: s))) }
        }
        return hits.sorted { $0.rank != $1.rank ? $0.rank > $1.rank : $0.entry.id < $1.entry.id }.prefix(6).map { item($0.entry, $0.score) }
    }

    func favorites(_ ids: [String]) -> [Item] {
        let wanted = Set(ids.filter { $0.hasPrefix("settings.") })
        return wanted.isEmpty ? [] : entries.filter { wanted.contains($0.id) }.map { item($0, 0) }
    }

    private func item(_ e: Entry, _ score: Int) -> Item {
        Item(id: e.id, title: e.title, subtitle: e.subtitle, icon: e.icon, score: score, action: .open(e.url),
             actions: [ItemAction("Open", .open(e.url)), ItemAction("Copy Link", .copy(e.url.absoluteString))])
    }
}
