import Foundation

/// Learns what you pick, and predicts what you want next.
///
/// Every past pick is a vote for its item. A vote counts for more when it's recent, and when now is like then:
/// a similar time of day, the same app in front, the same thing picked just before. An item's votes raise it in
/// every search. Votes cast with the same letters typed raise it most, so if `c` always ends in Claude, `c` finds
/// Claude first. Everything stays on this Mac in `history.json`.
final class Usage {
    static let shared = Usage(url: Paths.data.appendingPathComponent("usage.json"))

    struct Pick: Codable, Equatable {
        var id: String
        /// The first letters typed when you picked it (none: picked from the empty launcher, or inside a scope).
        var q: String
        var t: Double
        /// Path of the app that was in front.
        var app: String?
    }
    private struct History: Codable {
        var picks: [Pick] = []
        /// Votes carried over from the plain counts older versions kept.
        var carried: [String: Carried] = [:]
    }
    private struct Carried: Codable { var votes: Double; var t: Double }
    private struct OldCount: Codable { var count: Int; var last: Double }

    /// A pick with what the maths needs worked out once.
    private struct Vote { let item: Int; let t: Double; let hour: Double; let weekend: Bool; let app: String?; let previous: Int? }

    static let maxPicks = 3000
    private static let maxLetters = 10
    /// Two picks this close together (seconds) count as one following the other.
    private static let sequence: Double = 600

    private var history = History()
    private var votes: [Vote] = []
    private var itemIDs: [String] = []
    private var itemIndex: [String: Int] = [:]
    /// Typed letters → the votes cast with text starting with them.
    private var byPrefix: [String: [Int]] = [:]

    // Worked out for the moment the launcher opens.
    private var ready = false
    private var front: String?
    private var weights: [Double] = []
    private var standing: [Int] = []
    // Worked out for the latest query.
    private var queryKey: String?
    private var learned: [Int: Int] = [:]

    private let url: URL
    private let io = DispatchQueue(label: "blink.usage")

    /// `url`: the old counts file. The history sits next to it.
    init(url oldCounts: URL) {
        let dir = oldCounts.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("history.json")
        if let d = try? Data(contentsOf: url), let h = try? JSONDecoder().decode(History.self, from: d) {
            history = h
        } else if let d = try? Data(contentsOf: oldCounts), let old = try? JSONDecoder().decode([String: OldCount].self, from: d) {
            for (id, e) in old {
                guard let key = Usage.key(id) else { continue }
                // Those picks were spread over the time before `last`, so they are worth a bit less than fresh ones.
                history.carried[key] = Carried(votes: Double(min(e.count, 60)) * 0.6, t: e.last)
            }
        }
        rebuild()
    }

    /// The name picks are counted under, or nil for one-off rows (a sum, a URL, a web search, something copied).
    static func key(_ id: String) -> String? {
        for prefix in ["calc", "url", "web.", "clip.", "error", "demo", "mes.new.", "window.", "tab.", "allow."] where id.hasPrefix(prefix) { return nil }
        return Pins.key(for: id) ?? id
    }

    /// What typed text is filed under.
    static func letters(_ query: String) -> String {
        String(query.trimmingCharacters(in: .whitespaces).lowercased().prefix(maxLetters))
    }

    // MARK: Recording

    func record(_ id: String, query: String = "", now: Date = Date()) {
        guard let id = Usage.key(id) else { return }
        history.picks.append(Pick(id: id, q: Usage.letters(query), t: now.timeIntervalSince1970, app: front))
        if history.picks.count > Usage.maxPicks + 200 {
            history.picks.removeFirst(history.picks.count - Usage.maxPicks)
            rebuild()
        } else {
            add(history.picks[history.picks.count - 1])
        }
        ready = false
        save()
    }

    /// Forgets everything learned.
    func reset() {
        history = History()
        rebuild()
        save()
    }

    var isEmpty: Bool { history.picks.isEmpty && history.carried.isEmpty }

    /// Waits for the file to be written (tests, and before quitting).
    func flush() { io.sync {} }

    private func save() {
        let snapshot = history, url = self.url
        io.async { try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic) }
    }

    private func rebuild() {
        votes = []
        byPrefix = [:]
        itemIDs = []
        itemIndex = [:]
        history.carried.keys.sorted().forEach { _ = index($0) }
        history.picks.forEach(add)
        ready = false
    }

    private func index(_ id: String) -> Int {
        if let i = itemIndex[id] { return i }
        itemIDs.append(id)
        itemIndex[id] = itemIDs.count - 1
        return itemIDs.count - 1
    }

    private func add(_ p: Pick) {
        let item = index(p.id)
        let (hour, weekend) = Usage.clock(p.t)
        let previous = votes.last.flatMap { p.t - $0.t < Usage.sequence && p.t >= $0.t ? $0.item : nil }
        votes.append(Vote(item: item, t: p.t, hour: hour, weekend: weekend, app: p.app, previous: previous))
        var prefix = ""
        for c in p.q {
            prefix.append(c)
            byPrefix[prefix, default: []].append(votes.count - 1)
        }
    }

    private static func clock(_ t: Double) -> (hour: Double, weekend: Bool) {
        let c = Calendar.current.dateComponents([.hour, .minute, .weekday], from: Date(timeIntervalSince1970: t))
        return (Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60, c.weekday == 1 || c.weekday == 7)
    }

    // MARK: Predicting

    /// Call when the launcher opens: weighs every past pick by how much it says about this moment.
    func begin(front: String? = nil, now: Date = Date()) {
        self.front = front.map(AppsProvider.listed)
        let t = now.timeIntervalSince1970
        let (hour, weekend) = Usage.clock(t)
        let previous = votes.last.flatMap { t - $0.t < Usage.sequence && t >= $0.t ? $0.item : nil }
        var totals = [Double](repeating: 0, count: itemIDs.count)
        for (id, c) in history.carried { totals[index(id)] += c.votes * Usage.fade(t - c.t) }
        weights = votes.map { v in
            var similar = 1.0
            let gap = abs(v.hour - hour), hours = min(gap, 24 - gap)
            similar += 2 * exp(-hours * hours / 4.5) * (v.weekend == weekend ? 1 : 0.4)
            if let front, v.app == front { similar += 1 }
            if let previous, v.previous == previous { similar += 3 }
            let w = similar * Usage.fade(t - v.t)
            totals[v.item] += w
            return w
        }
        // Twice the votes is a fixed step up, so one much-used app can't drown out everything else.
        standing = totals.map { min(Int(40 * log2(1 + $0)), 260) }
        ready = true
        queryKey = nil
    }

    /// New habits take over within days, but something you use a few times a year isn't forgotten.
    private static func fade(_ age: Double) -> Double {
        let days = max(age, 0) / 86_400
        return 0.8 * pow(0.5, days / 7) + 0.2 * pow(0.5, days / 90)
    }

    private func prepare(_ query: String) {
        if !ready { begin(front: front) }
        let key = Usage.letters(query)
        guard key != queryKey else { return }
        queryKey = key
        learned = [:]
        guard !key.isEmpty, let cast = byPrefix[key] else { return }
        var totals: [Int: Double] = [:]
        var all = 0.0
        for i in cast {
            totals[votes[i].item, default: 0] += weights[i]
            all += weights[i]
        }
        // An item's share of what these letters led to, held back while there is little to go on.
        for (item, w) in totals { learned[item] = Int(260 * w / (all + 1)) }
    }

    /// How much to raise an item that matches `query` with `score`.
    func bonus(_ id: String, query: String = "", score: Int = Int.max) -> Int {
        prepare(query)
        guard !itemIDs.isEmpty, let key = Usage.key(id), let i = itemIndex[key] else { return 0 }
        var habit = standing[i]
        let typed = queryKey?.count ?? 0
        if typed > 0 {
            // Being used a lot can't carry an item that hardly matches ("e" in the middle of "Google Chrome").
            let solid = min(30 * typed, 50)
            habit = habit * min(max(score, 0), solid) / solid
        }
        let total = habit + (learned[i] ?? 0)
        // You're already in this app, so you're probably after something else.
        return isFront(key) ? total * 2 / 5 : total
    }

    /// Whether you've shown that by typing exactly this, a code like "c", you mean something else than its scope:
    /// picked other things more often than the scope, and at least twice.
    func meansSomethingElse(_ query: String, than scope: String) -> Bool {
        prepare(query)
        guard let key = queryKey, !key.isEmpty, let cast = byPrefix[key] else { return false }
        let scope = itemIndex[scope]
        var others = 0, own = 0
        for i in cast.suffix(200) where history.picks[i].q == key { if votes[i].item == scope { own += 1 } else { others += 1 } }
        return others >= 2 && others > own
    }

    private func isFront(_ key: String) -> Bool { front.map { key == "app." + $0 } ?? false }

    /// What you're most likely after before typing anything, best first.
    func suggestions() -> [String] {
        prepare("")
        return standing.indices.filter { standing[$0] > 0 && !isFront(itemIDs[$0]) }
            .sorted { standing[$0] != standing[$1] ? standing[$0] > standing[$1] : itemIDs[$0] < itemIDs[$1] }
            .map { itemIDs[$0] }
    }
}
