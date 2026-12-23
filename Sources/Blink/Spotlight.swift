import CoreServices
import Foundation

/// One search at a time through the Spotlight index. Starting another stops the one before.
final class Spotlight {
    private let config: FilesConfig
    private let lock = NSLock()
    private var latest = 0

    /// How long to keep collecting once there's something to show, and how long to wait for that.
    private static let patience: TimeInterval = 0.25, longest: TimeInterval = 1.5

    init(config: FilesConfig) { self.config = config }

    static func escape(_ w: String) -> String {
        w.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "*", with: "\\*")
    }

    /// Documents and pictures people look for by what's in them. Not source code: it would drown everything else.
    private static let readable = ["public.image", "com.adobe.pdf", "public.composite-content", "public.presentation", "public.spreadsheet",
                                   "public.rtf", "net.daringfireball.markdown"].map { "kMDItemContentTypeTree == \"\($0)\"" }
        .joined(separator: " || ") + " || kMDItemContentType == \"public.plain-text\""
    /// Drawings used by code and websites, not pictures anyone looks for.
    private static let clutter = "kMDItemContentType != \"public.svg-image\" && kMDItemContentType != \"com.microsoft.ico\""

    /// Words that also say what kind of file you want: "invoice pdf", "zagreb photo".
    private static let kinds: [String: String] = {
        func tree(_ t: String...) -> String { t.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " || ") }
        let image = tree("public.image"), doc = tree("com.microsoft.word.doc", "org.openxmlformats.wordprocessingml.document", "com.apple.iwork.pages.sffpages",
                                                      "public.rtf", "com.adobe.pdf", "public.plain-text")
        let sheet = tree("public.spreadsheet", "public.comma-separated-values-text"), slides = tree("public.presentation")
        let shot = "kMDItemIsScreenCapture == 1", movie = tree("public.movie"), audio = tree("public.audio"), folder = tree("public.folder")
        return ["pdf": tree("com.adobe.pdf"), "pdfs": tree("com.adobe.pdf"), "image": image, "images": image, "photo": image, "photos": image,
                "picture": image, "pictures": image, "screenshot": shot, "screenshots": shot, "video": movie, "videos": movie, "movie": movie,
                "audio": audio, "song": audio, "folder": folder, "folders": folder, "document": doc, "documents": doc, "doc": doc, "docs": doc,
                "spreadsheet": sheet, "spreadsheets": sheet, "excel": sheet, "presentation": slides, "slides": slides, "zip": tree("public.zip-archive")]
    }()

    /// The words that aren't about the kind of file.
    static func notKinds(_ words: [String]) -> [String] { words.filter { kinds[$0.lowercased()] == nil } }

    /// Files with every word in their name, or of the kind it says.
    static func names(_ words: [String]) -> String {
        // Only a kind ("photos"): there can be a hundred thousand of them, so just the latest.
        let latest = notKinds(words).isEmpty ? " && kMDItemFSContentChangeDate >= $time.today(-90)" : ""
        return words.map { w in
            // One or two letters are inside nearly every name; starting a word with them says more, and is much faster.
            // A kind is mostly found by kind, so its name doesn't need the slow way either.
            let name = "kMDItemFSName == \"" + (w.count <= 2 || kinds[w.lowercased()] != nil ? "\(escape(w))*\"cdw" : "*\(escape(w))*\"cd")
            return "(" + name + (kinds[w.lowercased()].map { " || ((\($0))\(latest))" } ?? "") + ")"
        }.joined(separator: " && ")
    }

    /// Files with every word somewhere in their text or name. macOS reads the text in pictures and screenshots by itself.
    static func contents(_ words: [String]) -> String {
        "(\(readable)) && \(clutter) && " + words.map { w in
            let name = "kMDItemFSName == \"\(escape(w))*\"cdw"
            return "(" + (kinds[w.lowercased()] ?? "kMDItemTextContent == \"\(escape(w))*\"cdw") + " || " + name + ")"
        }.joined(separator: " && ")
    }

    /// Paths outside the folders you skip. A broad search gives what turned up in the first quarter of a second.
    /// Returns nil if a newer search took over.
    /// `after`: wait this long first, so fast typing starts one search instead of one per letter.
    func find(_ predicate: String, limit: Int, after delay: TimeInterval = 0) -> [String]? {
        lock.lock()
        latest += 1
        let mine = latest
        lock.unlock()
        func isLatest() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return mine == latest
        }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        guard isLatest(), let query = MDQueryCreate(nil, predicate as CFString, nil, nil) else { return isLatest() ? [] : nil }
        MDQuerySetSearchScope(query, config.scopes.map { ($0 as NSString).expandingTildeInPath } as CFArray, 0)
        MDQuerySetBatchingParameters(query, MDQueryBatchingParams(first_max_num: 200, first_max_ms: 20, progress_max_num: 2000, progress_max_ms: 20,
                                                                  update_max_num: 0, update_max_ms: 0))
        guard MDQueryExecute(query, 0) else { return [] }
        defer { MDQueryStop(query) }

        let excludes = config.excludes.map { "/" + $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" }
            + [".photoslibrary/", ".app/"]  // the insides of things you open as one
        var found: [String] = []
        var seen = 0
        let start = Date()
        while found.count < limit {
            CFRunLoopRunInMode(.defaultMode, 0.01, true)
            guard isLatest() else { return nil }
            let finished = MDQueryIsGatheringComplete(query), count = MDQueryGetResultCount(query)
            while seen < count, found.count < limit {
                let item = Unmanaged<MDItem>.fromOpaque(MDQueryGetResultAtIndex(query, seen)).takeUnretainedValue()
                seen += 1
                guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, !excludes.contains(where: { (path + "/").contains($0) }) else { continue }
                found.append(path)
            }
            let took = Date().timeIntervalSince(start)
            if finished || took > (found.isEmpty ? Spotlight.longest : Spotlight.patience) { break }
        }
        return isLatest() ? found : nil
    }
}

/// Finds documents, screenshots and pictures by the words inside them, in every search.
final class ContentsProvider: Provider {
    let name = "In your files"
    let isAsync = true
    let includeInGlobal = true
    let globalLimit: Int? = 3
    let globalBase = 30
    let isFallback = true
    private let spotlight: Spotlight

    init(config: FilesConfig) { spotlight = Spotlight(config: config) }

    /// Words worth looking for inside files: one of four letters or more, and nothing that's a sum.
    static func words(_ query: String) -> [String]? {
        let words = query.split(separator: " ").map(String.init)
        guard Spotlight.notKinds(words).contains(where: { $0.filter(\.isLetter).count >= 4 }), query.count <= 100 else { return nil }
        return words
    }

    func search(_ query: String) -> [Item] {
        guard let words = ContentsProvider.words(query) else { return [] }
        return ContentsProvider.best(spotlight.find(Spotlight.contents(words), limit: ContentsProvider.enough, after: 0.12) ?? [], words, 6)
            .map { ContentsProvider.item($0, words: words) }
    }

    /// Common words are in thousands of files; all of them get a look.
    static let enough = 5000

    static func named(_ path: String, _ words: [String]) -> Bool {
        let name = (path as NSString).lastPathComponent
        return words.allSatisfy { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Files named that first, then the ones added or changed last: those are usually the ones you mean.
    static func best(_ paths: [String], _ words: [String], _ count: Int) -> [String] {
        let wanted = Spotlight.notKinds(words)
        let dated = paths.map { path -> (path: String, named: Bool, date: Int) in
            var s = stat()
            guard stat(path, &s) == 0 else { return (path, false, 0) }
            return (path, named(path, wanted), Int(FilesProvider.changed(s).timeIntervalSince1970))
        }
        return dated.sorted { $0.named != $1.named ? $0.named : $0.date > $1.date }.prefix(count).map(\.path)
    }

    static func item(_ path: String, words: [String]) -> Item {
        let words = Spotlight.notKinds(words)
        return FilesProvider.item(path, words: named(path, words) ? nil : words)
    }
}
