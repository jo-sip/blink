import AppKit

/// Everything on disk: by name, by the words inside, and by kind ("invoice pdf"). Reached with ⌘F or the last row
/// of a search. Before you type, the files you used last.
final class FilesProvider: Provider {
    /// Not something you'd type by accident, so no letter is taken away from apps.
    static let scope = "files:"

    let name = "Files"
    let keyword: String? = FilesProvider.scope
    let codeHint: String? = "Recent files, or type to search · ⌘F"
    let isAsync = true
    let icon: Icon = .symbol("doc.text.magnifyingglass")
    let includeInGlobal: Bool
    private let config: FilesConfig
    private let names: Spotlight
    private let contents: Spotlight
    private let opened: Spotlight
    static let most = 50

    init(config: FilesConfig) {
        self.config = config
        names = Spotlight(config: config)
        contents = Spotlight(config: config)
        opened = Spotlight(config: config)
        includeInGlobal = config.includeInDefaultResults
    }

    // MARK: Rows

    static let pictures: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "tiff", "webp"]

    static func item(_ path: String, words: [String]? = nil) -> Item {
        let url = URL(fileURLWithPath: path)
        var about = [folder(of: path)]
        if let words { about.insert("Contains “\(words.joined(separator: " "))”", at: 0) }
        var s = stat()
        if stat(path, &s) == 0 { about.append(when(changed(s))) }
        let isPicture = pictures.contains(url.pathExtension.lowercased())
        let copyFile = Action.run {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
            Toast.show("Copied \(url.lastPathComponent)")
        }
        return Item(id: "file." + path, title: url.lastPathComponent, subtitle: about.joined(separator: " · "),
                    icon: isPicture ? .thumbnail(path) : .file(path),
                    action: .open(url), altAction: revealAction(path), preview: .file(path),
                    actions: [ItemAction("Open", .open(url)), ItemAction("Show in Finder", revealAction(path)),
                              ItemAction("Copy Path", .copy(path)), ItemAction("Copy File", copyFile)])
    }

    static func folder(of path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent, home = NSHomeDirectory()
        return dir == home || dir.hasPrefix(home + "/") ? "~" + dir.dropFirst(home.count) : dir
    }

    /// Added or changed, whichever came last: a download keeps the date it was made elsewhere.
    static func changed(_ s: stat) -> Date { Date(timeIntervalSince1970: TimeInterval(max(s.st_mtimespec.tv_sec, s.st_birthtimespec.tv_sec))) }

    static func when(_ d: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return "today"
        case 1: return "yesterday"
        case 2..<7: return "\(days) days ago"
        default:
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate(calendar.component(.year, from: d) == calendar.component(.year, from: now) ? "MMMd" : "MMMyyyy")
            return f.string(from: d)
        }
    }

    func favorites(_ ids: [String]) -> [Item] {
        ids.filter { $0.hasPrefix("file.") }.map { String($0.dropFirst(5)) }
            .filter { FileManager.default.fileExists(atPath: $0) }.map { FilesProvider.item($0) }
    }

    // MARK: Searching

    func search(_ query: String) -> [Item] {
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return recent() }
        guard query.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }

        // By name and by what's inside, at the same time.
        var inside: [String] = []
        let looking = DispatchGroup()
        let wordsInside = config.searchContents ? ContentsProvider.words(query) : nil
        if let wordsInside {
            DispatchQueue.global(qos: .userInitiated).async(group: looking) {
                inside = ContentsProvider.best(self.contents.find(Spotlight.contents(wordsInside), limit: ContentsProvider.enough) ?? [],
                                               wordsInside, FilesProvider.most)
            }
        }
        // Files you've opened are few and usually what you want, so they get a search of their own: a broad one
        // ("in") stops before it has seen everything.
        var used: [String] = []
        DispatchQueue.global(qos: .userInitiated).async(group: looking) {
            used = self.opened.find(Spotlight.names(words) + " && kMDItemLastUsedDate >= $time.today(-365)", limit: 1000) ?? []
        }
        let found = names.find(Spotlight.names(words), limit: ContentsProvider.enough) ?? []
        looking.wait()
        let named = FilesProvider.ranked(found, words, opened: Set(used)).prefix(FilesProvider.most)
        let shown = Set(named)
        return named.map { FilesProvider.item($0) }
            + inside.filter { !shown.contains($0) }.map { FilesProvider.item($0, words: wordsInside.map(Spotlight.notKinds)) }
    }

    /// Found, but after documents, pictures and folders with a name as good.
    private static let code: Set<String> = [
        "js", "cjs", "mjs", "jsx", "ts", "tsx", "map", "css", "scss", "json", "lock", "yml", "yaml", "toml", "xml", "plist", "py", "pyc", "pyi", "rb",
        "go", "rs", "c", "h", "cc", "cpp", "hpp", "m", "mm", "swift", "java", "kt", "class", "php", "sh", "sql", "vue", "svelte", "svg", "o", "d", "log", "snap",
    ]

    /// Best name first. Between similar names: recently changed, and not buried deep in other folders.
    static func ranked(_ paths: [String], _ words: [String], opened: Set<String> = [], now: Date = Date()) -> [String] {
        let q = fuzzyQuery(Spotlight.notKinds(words).joined(separator: " "))
        return Set(paths).union(opened).map { path -> (path: String, score: Double) in
            let name = (path as NSString).lastPathComponent
            // "invoice" is all of "invoice.pdf" as far as you're concerned.
            let stem = (name as NSString).deletingPathExtension
            var score = q.isEmpty ? 0 : Double(max(fuzzyScore(q, Searchable(name)) ?? 0, fuzzyScore(q, Searchable(stem)) ?? 0))
            var s = stat()
            if stat(path, &s) == 0 {
                let days = max(0, now.timeIntervalSince(changed(s)) / 86_400)
                score += 60 * pow(0.5, days / 30) + 30 * pow(0.5, days / 365)
            }
            if code.contains((name as NSString).pathExtension.lowercased()) { score -= 250 }
            if opened.contains(path) { score += 80 }
            score -= Double(path.utf8.reduce(0) { $0 + ($1 == 47 ? 1 : 0) }) * 4
            return (path, score)
        }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path }.map(\.path)
    }

    /// What you opened last, newest first.
    private func recent() -> [Item] {
        let paths = names.find("kMDItemLastUsedDate >= $time.today(-30) && kMDItemContentTypeTree != \"public.folder\" "
            + "&& kMDItemContentTypeTree != \"com.apple.application\"", limit: 1000) ?? []
        return paths.compactMap { path -> (String, Date)? in
            guard let item = MDItemCreate(nil, path as CFString), let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { return nil }
            return (path, used)
        }.sorted { $0.1 > $1.1 }.prefix(30).map { FilesProvider.item($0.0) }
    }
}

/// The last row of every search: the same words, in your files only.
final class FilesRowProvider: Provider {
    static let id = "files.all"
    let name = "Search files"

    func search(_ query: String) -> [Item] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, text.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
        return [Item(id: FilesRowProvider.id, title: "Search files for “\(text)”", icon: .symbol("doc.text.magnifyingglass"), shortcut: "⌘F",
                     score: -150, action: .search(FilesProvider.scope, text))]
    }
}
