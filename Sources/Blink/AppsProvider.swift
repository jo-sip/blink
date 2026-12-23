import AppKit

final class AppsProvider: Provider {
    let name = "Applications"
    private struct App {
        let name: String
        let path: String
        let key: Searchable
        let aliases: [(text: String, key: Searchable)]
        /// Another app has the same name, so say where this one is.
        var ambiguous = false
    }
    /// Paths of the apps that are open.
    private var open = Set<String>()
    private var apps: [App] = []
    private var lastScan = Date.distantPast
    private var scanning = false
    private let extraDirs: [String]
    /// Lowercased app name → its aliases.
    private let aliases: [String: [String]]
    /// Called on the main thread when a background scan changes the app list.
    var onReindex: (() -> Void)?

    init(extraDirs: [String], aliases: [String: [String]] = [:]) {
        self.extraDirs = extraDirs
        var clean: [String: [String]] = [:]
        for (app, list) in aliases {
            clean[AppsProvider.aliasKey(app), default: []] += list
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        }
        self.aliases = clean
    }

    /// "ChatGPT", "chatgpt" and "ChatGPT.app" all name the same app.
    static func aliasKey(_ app: String) -> String {
        let n = app.trimmingCharacters(in: .whitespaces).lowercased()
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    /// How well a query matches an alias. Only the start of an alias counts, not scattered letters. All of it
    /// scores like the app's own name; part of it ranks below real name matches, so "code" is still VS Code, not
    /// "codex".
    static func aliasScore(_ q: [UInt8], _ alias: Searchable) -> Int? {
        guard !q.isEmpty, alias.lower.starts(with: q), let s = fuzzyScore(q, alias) else { return nil }
        return q.count == alias.lower.count ? s : s - 100
    }

    private static func scan(_ extra: [String], _ aliases: [String: [String]]) -> [App] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let dirs = ["/Applications", "/System/Applications", home + "/Applications",
                    "/System/Library/CoreServices/Applications"] + extra.map { ($0 as NSString).expandingTildeInPath }
        var seen = Set<String>()
        var out: [App] = []
        func add(_ path: String) {
            guard !path.hasSuffix("/Blink.app"), seen.insert(path).inserted else { return }
            var n = fm.displayName(atPath: path)
            if n.hasSuffix(".app") { n.removeLast(4) }
            // The file name works too: the shown name may be translated ("Systemeinstellungen").
            let file = aliasKey((path as NSString).lastPathComponent)
            let other = aliases[aliasKey(n)] ?? aliases[file] ?? []
            out.append(App(name: n, path: path, key: Searchable(n), aliases: other.map { ($0, Searchable($0)) }))
        }
        func walk(_ dir: String, depth: Int) {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for e in entries where !e.hasPrefix(".") {
                let p = dir + "/" + e
                if e.hasSuffix(".app") { add(p) } else if depth > 0 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { walk(p, depth: depth - 1) }
                }
            }
        }
        dirs.forEach { walk($0, depth: 1) }
        add("/System/Library/CoreServices/Finder.app")
        let names = Dictionary(grouping: out, by: \.name)
        for i in out.indices where names[out[i].name]!.count > 1 { out[i].ambiguous = true }
        return out
    }

    /// Safari really lives deep in the system, with a link in /Applications. This gives the path Blink lists it by.
    static func listed(_ path: String) -> String {
        guard let r = path.range(of: "/Cryptexes/App/System/Applications/") else { return path }
        return "/Applications/" + path[r.upperBound...]
    }

    func scanNow() {
        apps = AppsProvider.scan(extraDirs, aliases)
        lastScan = Date()
    }

    /// Installed apps as Settings lists them for aliases: the shown name, plus every name an alias may be filed under.
    func installed() -> [(name: String, keys: Set<String>)] {
        if apps.isEmpty { scanNow() }
        return apps.map { ($0.name, [AppsProvider.aliasKey($0.name), AppsProvider.aliasKey(($0.path as NSString).lastPathComponent)]) }
    }

    /// Re-scan in the background at most once a minute.
    func refresh() {
        open = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map { AppsProvider.listed($0.path) } })
        guard !scanning, Date().timeIntervalSince(lastScan) > 60 else { return }
        scanning = true
        let extra = extraDirs, aliases = self.aliases
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AppsProvider.scan(extra, aliases)
            DispatchQueue.main.async {
                self.apps = found
                self.lastScan = Date()
                self.scanning = false
                self.onReindex?()
            }
        }
    }

    /// `alias`: the other name it was found by, shown so the match makes sense.
    private func item(_ a: App, _ score: Int, alias: String? = nil) -> Item {
        let open = Action.open(URL(fileURLWithPath: a.path))
        var about = self.open.contains(a.path) ? "Open now" : "Application"
        if a.ambiguous { about += " · " + (a.path as NSString).deletingLastPathComponent }
        return Item(id: "app." + a.path, title: a.name, subtitle: (alias.map { "“\($0)” · " } ?? "") + about, icon: .file(a.path), score: score,
                    action: open, altAction: revealAction(a.path),
                    actions: [ItemAction("Open", open), ItemAction("Show in Finder", revealAction(a.path)),
                              ItemAction("Copy Path", .copy(a.path))])
    }

    func favorites(_ ids: [String]) -> [Item] {
        let wanted = Set(ids.filter { $0.hasPrefix("app.") }.map { String($0.dropFirst(4)) })
        return apps.filter { wanted.contains($0.path) }.map { item($0, 0) }
    }

    func search(_ query: String) -> [Item] {
        if query.isEmpty { return [] }  // the engine suggests what you're likely to want
        let q = fuzzyQuery(query)
        var out: [Item] = []
        for a in apps {
            var best = fuzzyScore(q, a.key)
            var via: String?
            for alias in a.aliases {
                if let s = AppsProvider.aliasScore(q, alias.key), s > best ?? Int.min { (best, via) = (s, alias.text) }
            }
            if let best { out.append(item(a, best, alias: via)) }
        }
        return out
    }
}
