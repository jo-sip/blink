import AppKit
import ApplicationServices

/// Browser tabs and windows that are open now, found in every search; ↩ goes to them rather than opening another.
/// "tabs" and "windows" list them all.
final class OpenProvider: Provider {
    let name = "Open Tabs and Windows"

    /// Where tabs and windows come from (tests bring their own).
    struct Source {
        /// Browsers that are open: identifier, name, path, and whether Blink may see their tabs. Off the main thread.
        var browsers: () -> [(id: String, name: String, path: String, access: BrowserTabs.Access)]
        var tabs: (String) -> [OpenTab]?
        var mayUseWindows: () -> Bool
        var windows: ([AppWindows.App]) -> [OpenWindow]

        static let live = Source(
            browsers: {
                BrowserTabs.running().compactMap { a in
                    guard let id = a.bundleIdentifier, let path = a.bundleURL?.path else { return nil }
                    return (id, a.localizedName ?? id, path, BrowserTabs.access(id))
                }
            },
            tabs: BrowserTabs.list, mayUseWindows: AXIsProcessTrusted, windows: AppWindows.list)

        /// Screenshots with demo data must not show what you have open.
        static let none = Source(browsers: { [] }, tabs: { _ in nil }, mayUseWindows: { true }, windows: { _ in [] })
        static var standard: Source { ProcessInfo.processInfo.environment["BLINK_BROWSER_HOME"] == nil ? live : none }
    }

    private struct Window { let window: OpenWindow; let title: [[UInt8]]; let app: [[UInt8]] }
    private struct State {
        var tabs: [OpenTab] = []
        var windows: [OpenWindow] = []
        /// Browsers Blink may not look into yet: identifier, name, path.
        var locked: [(id: String, name: String, path: String)] = []
        var windowsLocked = false
    }

    private let wantsTabs: Bool
    private let wantsWindows: Bool
    private let source: Source
    private let pages: WebPagesProvider?
    /// Called on the main thread when the rows for what you've typed turn out to be out of date.
    var onChange: (() -> Void)?

    // Main thread only.
    private var state = State()
    private var tabIndex = WebIndex(pages: [])
    private var tabByKey: [String: OpenTab] = [:]
    private var browserPaths: [String: (name: String, path: String)] = [:]
    private var windows: [Window] = []
    private var reading = false
    private var lastQuery = ""

    /// `pages`: lends its icons and how much you use each page.
    init(tabs: Bool, windows: Bool, pages: WebPagesProvider? = nil, source: Source = .standard) {
        wantsTabs = tabs
        wantsWindows = windows
        self.pages = pages
        self.source = source
    }

    // MARK: Reading

    /// Looks again in the background each time the launcher opens. Until it's back, the last look will do.
    func refresh() {
        guard !reading else { return }
        reading = true
        let apps = AppWindows.running(), known = pages?.index
        DispatchQueue.global(qos: .userInitiated).async {
            let new = self.read(apps, known)
            DispatchQueue.main.async {
                self.reading = false
                self.apply(new)
            }
        }
    }

    func loadNow() { apply(read(AppWindows.running(), pages?.index)) }

    private typealias Fresh = (state: State, index: WebIndex, byKey: [String: OpenTab], paths: [String: (name: String, path: String)])

    private func read(_ apps: [AppWindows.App], _ known: WebIndex?) -> Fresh {
        var s = State()
        var paths: [String: (name: String, path: String)] = [:]
        var withTabs = Set<String>()
        if wantsTabs {
            for b in source.browsers() {
                paths[b.id] = (b.name, b.path)
                switch b.access {
                case .allowed:
                    // When a browser is too busy to answer, its windows still show.
                    if let list = source.tabs(b.id) {
                        s.tabs += list
                        withTabs.insert(b.path)
                    }
                case .denied, .notAsked: s.locked.append((b.id, b.name, b.path))
                case .notRunning: break
                }
            }
        }
        if wantsWindows {
            if source.mayUseWindows() {
                // A browser's windows are named after their front tab, which is there already.
                s.windows = source.windows(apps.filter { !withTabs.contains($0.path) }).filter { !$0.current }
            } else {
                s.windowsLocked = true
            }
        }
        var byKey: [String: OpenTab] = [:]
        var list: [WebPage] = []
        for t in s.tabs {
            guard let key = WebIndex.key(t.url), byKey[key] == nil else { continue }
            byKey[key] = t
            var page = known?.page(key) ?? WebPage(url: t.url, title: t.title)
            (page.url, page.open) = (t.url, true)
            if !t.title.isEmpty { page.title = t.title }
            list.append(page)
        }
        return (s, WebIndex(pages: list), byKey, paths)
    }

    private func apply(_ new: Fresh) {
        let before = rows(lastQuery).map { [$0.id, $0.title] }
        (state, tabIndex, tabByKey, browserPaths) = (new.state, new.index, new.byKey, new.paths)
        windows = state.windows.map { Window(window: $0, title: matchWords($0.title), app: matchWords($0.app)) }
        // Titles change all the time; only redraw for one that's on screen.
        if rows(lastQuery).map({ [$0.id, $0.title] }) != before { onChange?() }
    }

    // MARK: Searching

    /// Just under an app that fits by name.
    private static let top = 199

    func search(_ query: String) -> [Item] {
        lastQuery = query
        return rows(query)
    }

    private func rows(_ query: String) -> [Item] {
        let q = matchWords(query)
        guard let first = q.first, q.reduce(0, { $0 + $1.count }) >= 3 else { return [] }
        // "tabs", "windows", "tabs recipe": all of them, or those that match.
        let word = String(decoding: first, as: UTF8.self), rest = Array(q.dropFirst())
        if wantsTabs, word == "tabs" || (word == "tab" && !rest.isEmpty) { return all(allTabs(rest)) }
        if wantsWindows, word == "windows" || (word == "window" && !rest.isEmpty) { return all(allWindows(rest)) }
        return findTabs(query) + findWindows(q)
    }

    private func all(_ items: [Item]) -> [Item] {
        items.enumerated().map { i, item in
            var it = item
            it.score = max(OpenProvider.top - i, 100)
            return it
        }
    }

    private func allTabs(_ words: [[UInt8]]) -> [Item] {
        var seen = Set<String>()
        let tabs = state.tabs.filter { t in
            guard let key = WebIndex.key(t.url), seen.insert(key).inserted else { return false }
            return wordsMatch(words, matchWords(t.title + " " + key))
        }
        return tabs.map { tab($0, id: "tab." + WebPagesProvider.hash($0.url), score: 0) } + state.locked.map(ask)
    }

    private func allWindows(_ words: [[UInt8]]) -> [Item] {
        (state.windowsLocked ? [askForWindows()] : []) + windows.filter { wordsMatch(words, $0.title + $0.app) }.map { window($0.window, 0) }
    }

    private func findTabs(_ query: String) -> [Item] {
        tabIndex.find(query, most: 4).compactMap { hit in
            guard let key = WebIndex.key(hit.entry.page.url), let t = tabByKey[key] else { return nil }
            // The same id as the page has in your history, so only the higher of the two is shown: this one.
            return tab(t, id: WebPagesProvider.id(t.url), score: min(hit.score + 30, OpenProvider.top))
        }
    }

    private func findWindows(_ q: [[UInt8]]) -> [Item] {
        let hits = windows.compactMap { w -> (OpenWindow, Int)? in
            guard wordsMatch(q, w.title + w.app) else { return nil }
            let inTitle = q.filter { t in w.title.contains { $0.starts(with: t) } }.count
            // Only the app's name: worth a row when there's more than one to choose from.
            if inTitle == 0 { return windows.filter { $0.window.pid == w.window.pid }.count > 1 ? (w.window, 85) : nil }
            return (w.window, inTitle == q.count ? (w.title.starts(with: q) ? 125 : 110) : 100)
        }
        return hits.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .prefix(3).map { window($0.element.0, $0.element.1) }
    }

    // MARK: Rows

    private func tab(_ t: OpenTab, id: String, score: Int) -> Item {
        let browser = browserPaths[t.browser]
        let address = WebIndex.key(t.url).map(WebIndex.address) ?? t.url
        let icon = pages?.index.icon(t.url).map { Icon.site($0) } ?? browser.map { .file($0.path) } ?? .symbol("globe")
        let show = Action.run { BrowserTabs.show(t) }
        var actions = [ItemAction("Switch to Tab", show)]
        if let url = URL(string: t.url) { actions.append(ItemAction("Open in New Tab", .open(url))) }
        actions.append(ItemAction("Copy Link", .copy(t.url)))
        return Item(id: id, title: WebIndex.tidy(t.title).isEmpty ? address : WebIndex.tidy(t.title),
                    subtitle: "Open tab in \(browser?.name ?? "your browser") · \(address)", icon: icon, score: score, action: show, actions: actions)
    }

    private func window(_ w: OpenWindow, _ score: Int) -> Item {
        let show = Action.run { AppWindows.show(w) }
        return Item(id: "window.\(w.pid).\(w.number).\(w.title)", title: w.title, subtitle: "Open window in \(w.app)", icon: .file(w.appPath),
                    score: score, action: show, actions: [ItemAction("Switch to Window", show)])
    }

    private func ask(_ b: (id: String, name: String, path: String)) -> Item {
        let allow = Action.run { [weak self] in BrowserTabs.allow(b.id) { _ in self?.refresh() } }
        return Item(id: "allow.\(b.id)", title: "Let Blink see your tabs in \(b.name)", subtitle: "macOS asks once. Tabs are only read on this Mac.",
                    icon: .file(b.path), action: allow, actions: [ItemAction("Allow…", allow)])
    }

    private func askForWindows() -> Item {
        let allow = Action.run { Permissions.askForAccessibility() }
        return Item(id: "allow.windows", title: "Let Blink see and switch to your windows", subtitle: "Turn on Blink under Accessibility",
                    icon: .symbol("macwindow"), action: allow, actions: [ItemAction("Allow…", allow)])
    }
}
