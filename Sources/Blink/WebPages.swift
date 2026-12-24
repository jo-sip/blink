import AppKit
import CryptoKit

/// Pages you've visited and your bookmarks, found in every search by title, site and address.
/// Read from the browsers on this Mac into memory; Blink keeps no copy of its own.
final class WebPagesProvider: Provider {
    let name = "Web Pages"
    static let prefix = "page."

    private let history: Bool
    private let bookmarks: Bool
    private let home: String
    private let usage: Usage
    /// Main thread only.
    private(set) var index = WebIndex(pages: [])

    // Only touched on `io`.
    private struct Read<T> { var stamp = ""; var value: T }
    private let io = DispatchQueue(label: "blink.pages", qos: .utility)
    private var pagesRead: [String: Read<[WebPage]>] = [:]
    private var iconsRead: [String: Read<(pages: [String: Int], pictures: [Int: Data])>] = [:]
    private var lastLook = Date.distantPast
    private var entries: [String: WebIndex.Entry] = [:]

    init(history: Bool, bookmarks: Bool, home: String = Browser.home, usage: Usage = .shared) {
        self.history = history
        self.bookmarks = bookmarks
        self.home = home
        self.usage = usage
    }

    // MARK: Reading

    /// Picks up new pages in the background as the launcher opens, reading only what changed.
    func refresh() {
        io.async {
            guard Date().timeIntervalSince(self.lastLook) > 15, let new = self.read() else { return }
            DispatchQueue.main.async { self.index = new }
        }
    }

    func loadNow() { if let new = io.sync(execute: { read() }) { index = new } }

    /// nil when nothing changed.
    private func read() -> WebIndex? {
        lastLook = Date()
        var changed = false
        var all: [WebPage] = []
        var icons: [String: String] = [:], pictures: [String: Data] = [:]
        for b in Browser.all(home: home) {
            let stamp = Browser.stamp([b.history, b.bookmarks])
            if pagesRead[b.history]?.stamp != stamp {
                // Unreadable right now: keep the old pages, and try again next time.
                if let visited = history ? b.readHistory() : [], let marked = bookmarks ? b.readBookmarks() : [] {
                    pagesRead[b.history] = Read(stamp: stamp, value: visited + marked)
                    changed = true
                }
            }
            all += pagesRead[b.history]?.value ?? []
            guard let path = b.icons, pagesRead[b.history]?.value.isEmpty == false else { continue }
            let iconStamp = Browser.stamp([path])
            if iconsRead[path]?.stamp != iconStamp, let new = b.readIcons() {
                iconsRead[path] = Read(stamp: iconStamp, value: new)
                changed = true
            }
            if let read = iconsRead[path]?.value {
                for (url, id) in read.pages where icons[url] == nil && read.pictures[id] != nil { icons[url] = "\(path)#\(id)" }
                for (id, data) in read.pictures { pictures["\(path)#\(id)"] = data }
            }
        }
        guard changed else { return nil }
        let new = WebIndex(pages: all, icons: icons, known: entries)
        entries = Dictionary(new.entries.map { ($0.page.url, $0) }, uniquingKeysWith: { a, _ in a })
        let used = Set(new.entries.compactMap(\.icon))
        SiteIcons.shared.set(pictures.filter { used.contains($0.key) })
        return new
    }

    // MARK: Searching

    func search(_ query: String) -> [Item] {
        // The most promising ones, then your own picks among them decide.
        let hits = index.find(query, most: 30).map { hit -> (entry: WebIndex.Entry, score: Int, id: String, rank: Int) in
            let id = WebPagesProvider.id(hit.entry.page.url)
            return (hit.entry, hit.score, id, hit.score + usage.bonus(id, query: query, score: hit.score))
        }
        var shown = Set<String>()
        var out: [Item] = []
        for hit in hits.sorted(by: { $0.rank > $1.rank }) {
            // Many addresses, one page as far as you can tell.
            guard shown.insert(hit.entry.host + "\n" + hit.entry.title.lowercased()).inserted else { continue }
            guard let item = WebPagesProvider.item(hit.entry, id: hit.id, score: hit.score) else { continue }
            out.append(item)
            if out.count == 4 { break }
        }
        return out
    }

    /// What picks are remembered under. Not the address itself, so that never ends up in Blink's files.
    static func id(_ url: String) -> String { prefix + hash(url) }

    /// The same for every way of writing one address.
    static func hash(_ url: String) -> String {
        Data(SHA256.hash(data: Data((WebIndex.key(url) ?? url).utf8)).prefix(12)).base64EncodedString()
    }

    static func item(_ e: WebIndex.Entry, id: String, score: Int) -> Item? {
        guard let url = URL(string: e.page.url) else { return nil }
        var about = [e.address]
        if e.page.bookmarked { about.append("Bookmark") }
        if e.page.last > 0 { about.append(FilesProvider.when(Date(timeIntervalSince1970: e.page.last))) }
        return Item(id: id, title: e.title, subtitle: about.joined(separator: " · "), icon: e.icon.map { .site($0) } ?? .symbol("globe"),
                    score: score, action: .open(url),
                    actions: [ItemAction("Open", .open(url)), ItemAction("Copy Link", .copy(e.page.url))])
    }

    /// With an app or setting that clearly fits what you typed, only pages that fit as clearly are worth a row.
    static func trim(_ items: [Item]) -> [Item] {
        var room = 2
        var seen = Set<String>()  // an open tab is usually in the history too
        return items.filter { item in
            guard item.id.hasPrefix(prefix) else { return true }
            guard seen.insert(item.id).inserted, item.score >= WebIndex.clear, room > 0 else { return false }
            room -= 1
            return true
        }
    }
}

/// Pages arranged so a keystroke only looks at the few that could match.
final class WebIndex {
    struct Entry {
        var page: WebPage
        let title: String
        let host: String
        /// Host and path, as shown.
        let address: String
        let isRoot: Bool
        /// " word word" for the title, the site and the path.
        let titleWords: [UInt8], siteWords: [UInt8], pathWords: [UInt8]
        /// The title as the browser had it, to tell whether this can be used again.
        let rawTitle: String
        var icon: String?
        /// How much you use it: 0 to about 40.
        var weight = 0
    }

    /// The site you typed, and you go there. Apps that clearly fit start a little higher (`Engine.clearFit`).
    static let clear = 150
    private static let top = 195

    let entries: [Entry]
    /// The words of all entries in one piece, and where each entry's title, site and path start.
    private var text: [UInt8] = []
    private var starts: [Int32] = []
    /// First three letters of a word → the entries with one, most used first.
    private var byStart: [UInt32: [Int32]] = [:]

    /// `known`: entries from last time, by address, so only new pages need preparing.
    init(pages: [WebPage], icons: [String: String] = [:], known: [String: Entry] = [:], now: Date = Date()) {
        var merged: [String: Entry] = [:]
        for p in pages {
            guard let key = WebIndex.key(p.url), p.bookmarked || p.open || !WebIndex.isNoise(key) else { continue }
            if var e = merged[key] {
                e.page.visits += p.visits
                e.page.typed += p.typed
                e.page.last = max(e.page.last, p.last)
                e.page.bookmarked = e.page.bookmarked || p.bookmarked
                // A bookmark's name may be your own, so it wins.
                if p.bookmarked, !p.title.isEmpty, p.title != e.rawTitle {
                    var page = e.page
                    page.title = p.title
                    e = WebIndex.entry(page, key: key, alsoNamed: e.title)
                }
                merged[key] = e
            } else if var e = known[p.url], e.rawTitle == p.title {
                e.page = p
                merged[key] = e
            } else if !p.title.isEmpty || p.bookmarked || p.open || p.typed > 0 {
                merged[key] = WebIndex.entry(p, key: key)
            }
        }
        // You go to a site's pages but never through its front page: typing its name should still get you there.
        for (host, own) in Dictionary(grouping: merged.values.filter { $0.page.last > 0 && !$0.page.open }, by: \.host) where own.count >= 3 && merged[host] == nil {
            let visits = own.reduce(0) { $0 + $1.page.visits }
            guard visits >= 10, let some = own.first, let scheme = some.page.url.range(of: "://") else { continue }
            let front = WebPage(url: some.page.url[..<scheme.upperBound] + host + "/", title: host, visits: visits / 4,
                                last: own.map(\.page.last).max() ?? 0)
            merged[host] = WebIndex.entry(front, key: host)
        }
        // A page without an icon of its own gets the one most used on its site.
        var bySite: [String: [String: Int]] = [:]
        for e in merged.values { if let i = icons[e.page.url] { bySite[e.host, default: [:]][i, default: 0] += 1 } }
        let siteIcon = bySite.mapValues { $0.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key }
        siteIcons = siteIcon.compactMapValues { $0 }
        let t = now.timeIntervalSince1970
        entries = merged.values.map { e in
            var e = e
            e.icon = icons[e.page.url] ?? siteIcon[e.host] ?? nil
            e.weight = WebIndex.weight(e.page, now: t)
            return e
        }.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.page.last != $1.page.last ? $0.page.last > $1.page.last : $0.page.url < $1.page.url }

        for (i, e) in entries.enumerated() {
            var seen = Set<UInt32>()
            for part in [e.titleWords, e.siteWords, e.pathWords] {
                starts.append(Int32(text.count))
                text += part
                for j in part.indices where part[j] == 32 && j + 3 < part.count {
                    guard part[j + 2] != 32, part[j + 3] != 32 else { continue }
                    let k = WebIndex.start(part[(j + 1)...])
                    if seen.insert(k).inserted { byStart[k, default: []].append(Int32(i)) }
                }
            }
        }
        starts.append(Int32(text.count))
    }

    private let siteIcons: [String: String]
    /// Address → entry, made when first needed.
    private lazy var byKey = Dictionary(entries.compactMap { e in WebIndex.key(e.page.url).map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
    private let lock = NSLock()

    private func entry(_ key: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return byKey[key]
    }

    func page(_ key: String) -> WebPage? { entry(key)?.page }

    func icon(_ url: String) -> String? {
        guard let key = WebIndex.key(url) else { return nil }
        return entry(key)?.icon ?? siteIcons[WebIndex.host(key)]
    }

    private static func start(_ w: ArraySlice<UInt8>) -> UInt32 {
        let i = w.startIndex
        return UInt32(w[i]) << 16 | UInt32(w[i + 1]) << 8 | UInt32(w[i + 2])
    }

    // MARK: Preparing pages

    private static let tracking: Set<String> = ["gclid", "fbclid", "msclkid", "igshid", "mc_cid", "mc_eid", "ref_src"]

    /// The same for every way of writing one address: no scheme, "www.", last slash, place on the page or tracking codes.
    static func key(_ url: String) -> String? {
        guard let r = url.range(of: "://"), url.hasPrefix("http") else { return nil }
        var s = String(url[r.upperBound...])
        if let hash = s.firstIndex(of: "#"), !s[hash...].hasPrefix("#/"), !s[hash...].hasPrefix("#!") { s = String(s[..<hash]) }
        if let mark = s.firstIndex(of: "?") {
            let kept = s[s.index(after: mark)...].split(separator: "&").filter { p in
                let name = p.prefix { $0 != "=" }
                return !name.hasPrefix("utm_") && !tracking.contains(String(name))
            }
            s = String(s[..<mark]) + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&"))
        }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        while s.hasSuffix("/") { s.removeLast() }
        return s.isEmpty ? nil : s
    }

    private static let passing: Set<String> = ["login", "signin", "sign_in", "sign-in", "logout", "signout", "oauth", "oauth2", "authorize", "callback", "sso", "saml"]

    /// Pages you only pass through: search results and signing in.
    static func isNoise(_ key: String) -> Bool {
        let host = key.prefix { $0 != "/" && $0 != "?" }
        let path = key.dropFirst(host.count).prefix { $0 != "?" }
        let query = key.dropFirst(host.count + path.count)
        if host.hasPrefix("google.") && (path == "/search" || path == "/url") { return true }
        if ["bing.com", "search.brave.com", "kagi.com", "ecosia.org"].contains(host) && path == "/search" { return true }
        if host == "duckduckgo.com" && (query.hasPrefix("?q=") || query.contains("&q=")) { return true }
        if host == "accounts.google.com" || host.hasPrefix("login.") || host.hasPrefix("auth.") { return true }
        return path.split(separator: "/").suffix(2).contains { passing.contains($0.lowercased()) }
    }

    private static func words(_ s: String, most: Int = 40) -> [UInt8] {
        MessagesProvider.words(s).prefix(most).flatMap { [32] + Array($0.utf8.prefix(40)) }
    }

    static func host(_ key: String) -> String { String(key.prefix { $0 != "/" && $0 != "?" }) }

    private static func path(_ key: String) -> String {
        let path = key.dropFirst(host(key).count).prefix { $0 != "?" }
        return path.removingPercentEncoding ?? String(path)
    }

    /// Site and path, short enough for a row.
    static func address(_ key: String) -> String {
        let address = host(key) + path(key)
        return address.count > 64 ? String(address.prefix(63)) + "…" : address
    }

    /// Some sites escape their titles twice, so browsers keep "&quot;" where a quote was meant.
    static func unescape(_ s: String) -> String {
        guard s.contains("&"), s.contains(";") else { return s }
        let named = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " ", "ndash": "–", "mdash": "—",
                     "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "middot": "·", "bull": "•"]
        var out = "", rest = s[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            if let end = rest.prefix(10).firstIndex(of: ";") {
                let code = rest[rest.index(after: amp)..<end]
                var char = named[String(code)]
                if code.hasPrefix("#") {
                    let digits = code.dropFirst()
                    let n = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                    char = n.flatMap { $0 >= 32 ? Unicode.Scalar($0) : nil }.map { String(Character($0)) }
                }
                if let char {
                    out += char
                    rest = rest[rest.index(after: end)...]
                    continue
                }
            }
            out += "&"
            rest = rest.dropFirst()
        }
        return out + rest
    }

    /// On one line, without a count of what's new.
    static func tidy(_ title: String) -> String {
        var title = unescape(title).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // "(3) YouTube": three new things back then.
        if title.hasPrefix("("), let end = title.firstIndex(of: ")"), title[title.index(after: title.startIndex)..<end].allSatisfy({ $0.isNumber || $0 == "+" }) {
            let rest = title[title.index(after: end)...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { title = rest }
        }
        return title
    }

    private static func entry(_ p: WebPage, key: String, alsoNamed other: String = "") -> Entry {
        let host = host(key), address = address(key), title = tidy(p.title)
        return Entry(page: p, title: title.isEmpty ? address : title, host: host,
                     address: address,
                     isRoot: key == host, titleWords: words(title + " " + other), siteWords: words(host), pathWords: words(path(key), most: 12),
                     rawTitle: p.title)
    }

    static func weight(_ p: WebPage, now: Double) -> Int {
        let days = max(0, now - p.last) / 86_400
        let fade = p.last > 0 ? 0.3 + 0.7 * pow(0.5, days / 14) : 0
        return Int(min(7 * log2(1 + Double(p.visits + 3 * p.typed)) * fade, 40)) + (p.bookmarked ? 20 : 0)
    }

    // MARK: Finding

    /// In nearly every address, so they say nothing.
    private static let everywhere: Set<String> = ["www", "com", "org", "net", "http", "https", "html"]

    /// Pages where every typed word starts a word of the title, the site or the address. Best first.
    func find(_ query: String, most: Int = 30) -> [(entry: Entry, score: Int)] {
        let typed = MessagesProvider.words(query).filter { !WebIndex.everywhere.contains($0) }.map { Array($0.utf8) }
        let long = typed.filter { $0.count >= 3 }
        guard !long.isEmpty, typed.count <= 12 else { return [] }
        var candidates: [Int32]?
        for w in long {
            guard let list = byStart[WebIndex.start(w[...])] else { return [] }
            if list.count < candidates?.count ?? .max { candidates = list }
        }
        let needles = typed.map { [32] + $0 }
        let phrase = needles.flatMap { $0 }
        var hits: [(i: Int32, score: Int)] = []
        text.withUnsafeBufferPointer { text in
            for i in candidates ?? [] {
                if let s = score(Int(i), needles, phrase, text) { hits.append((i, s)) }
            }
        }
        // Entries are in order of use, which settles ties.
        return hits.sorted { $0.score != $1.score ? $0.score > $1.score : $0.i < $1.i }.prefix(most).map { (entries[Int($0.i)], $0.score) }
    }

    private func score(_ i: Int, _ needles: [[UInt8]], _ phrase: [UInt8], _ text: UnsafeBufferPointer<UInt8>) -> Int? {
        let base = text.baseAddress!
        func find(_ word: [UInt8], _ part: Int) -> UnsafePointer<UInt8>? {
            let from = Int(starts[i * 3 + part]), to = Int(starts[i * 3 + part + 1])
            guard to - from >= word.count else { return nil }
            guard let found = memmem(base + from, to - from, word, word.count) else { return nil }
            return UnsafePointer(found.assumingMemoryBound(to: UInt8.self))
        }
        let site = base + Int(starts[i * 3 + 1]), siteEnd = base + Int(starts[i * 3 + 2])
        var inTitle = 0, inSite = 0, first = false
        var covered = 0.0  // how much of the site's words was typed
        for w in needles {
            let title = find(w, 0) != nil, here = find(w, 1)
            if title { inTitle += 1 }
            if let here {
                inSite += 1
                if here == site { first = true }
                var end = here + w.count
                while end < siteEnd, end.pointee != 32 { end += 1 }
                covered += Double(w.count - 1) / Double(end - here - 1)
            }
            if !title, here == nil, find(w, 2) == nil { return nil }
        }
        let e = entries[i]
        var s: Int
        if inSite == needles.count {
            // "the" starts a lot of sites; "github" is one.
            let all = covered / Double(needles.count)
            s = 70 + Int(all * (e.isRoot ? 60 : 30)) + (all == 1 ? 10 : 0) + (first ? 10 : 0)
        } else if inTitle == needles.count {
            s = find(phrase, 0).map { $0 == base + Int(starts[i * 3]) ? 90 : 80 } ?? 70
        } else if inTitle + inSite >= needles.count {
            s = 75
        } else {
            // The address alone says little about a page.
            guard inTitle + inSite > 0 || needles.contains(where: { $0.count > 4 }) else { return nil }
            s = inTitle + inSite > 0 ? 50 : 25
        }
        return min(s + e.weight, WebIndex.top)
    }
}

/// The icons of sites, on a tile they show up on: many are made for a white page and vanish on a dark one, and
/// browsers in dark mode keep the white version of others.
final class SiteIcons {
    static let shared = SiteIcons()
    private let lock = NSLock()
    private var data: [String: Data] = [:]
    private var images: [String: NSImage] = [:]

    func set(_ pictures: [String: Data]) {
        lock.lock()
        for key in Array(images.keys) where pictures[key] != data[key] { images[key] = nil }
        data = pictures
        lock.unlock()
    }

    func image(_ key: String) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        if let img = images[key] { return img }
        guard let d = data[key], let icon = NSImage(data: d), icon.isValid else { return nil }
        let tile = NSColor(white: SiteIcons.isLight(icon) ? 0.13 : 1, alpha: 0.95)
        let img = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { _ in
            tile.setFill()
            NSBezierPath(roundedRect: NSRect(x: 3, y: 3, width: 26, height: 26), xRadius: 6, yRadius: 6).fill()
            NSGraphicsContext.current?.imageInterpolation = .high
            icon.draw(in: NSRect(x: 7, y: 7, width: 18, height: 18))
            return true
        }
        images[key] = img
        return img
    }

    /// A white shape with nothing behind it.
    static func isLight(_ icon: NSImage) -> Bool {
        let n = 16
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep), let px = rep.bitmapData else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        var cover = 0, light = 0  // colours are already multiplied by how solid they are
        for i in 0..<(n * n) {
            cover += Int(px[i * 4 + 3])
            light += Int(min(px[i * 4], px[i * 4 + 1], px[i * 4 + 2]))
        }
        return cover > 0 && cover < n * n * 255 * 95 / 100 && light > cover * 85 / 100
    }
}
