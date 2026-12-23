import AppKit

/// Runs the shortcuts from Apple's Shortcuts app, through the `shortcuts` command that comes with macOS.
final class ShortcutsProvider: Provider {
    let name = "Shortcuts"

    struct Entry {
        /// What the command knows it by: the identifier, or the name on macOS versions that don't list identifiers.
        let ref: String
        let title: String
        let key: Searchable
        let words: [[UInt8]]

        init(ref: String, title: String) {
            self.ref = ref
            self.title = title
            key = Searchable(title)
            words = matchWords(title)
        }
    }

    private var entries: [Entry]
    private let tool: String
    private var lastLoad = Date.distantPast
    private var loading = false
    /// Called on the main thread with the shortcut's name and what went wrong.
    var onFailure: ((String, String) -> Void)?

    init(entries: [Entry] = [], tool: String = "/usr/bin/shortcuts") {
        self.entries = entries
        self.tool = tool
    }

    // MARK: Listing

    /// One line of `shortcuts list --show-identifiers`: "Pomodoro (9CEAE38A-…)".
    static func parse(_ line: String) -> Entry? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        if line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) {
            let id = String(line[open.upperBound...].dropLast())
            if UUID(uuidString: id) != nil { return Entry(ref: id, title: String(line[..<open.lowerBound])) }
        }
        return Entry(ref: line, title: line)
    }

    /// Slow (it runs a command), so not on the main thread.
    private static func list(_ tool: String) -> [Entry] {
        for args in [["list", "--show-identifiers"], ["list"]] {
            if case let (out, _, 0)? = call(tool, args, output: true, timeout: 10) {
                return out.split(separator: "\n").compactMap { parse(String($0)) }
            }
        }
        return []
    }

    func loadNow() { entries = ShortcutsProvider.list(tool) }

    /// Re-reads the list in the background, at most once a minute.
    func refresh() {
        guard !loading, Date().timeIntervalSince(lastLoad) > 60 else { return }
        loading = true
        DispatchQueue.global(qos: .utility).async { [tool] in
            let found = ShortcutsProvider.list(tool)
            DispatchQueue.main.async {
                self.entries = found
                self.lastLoad = Date()
                self.loading = false
            }
        }
    }

    // MARK: Running

    /// Runs the command and waits. Its input is closed: `shortcuts run` otherwise waits forever for some.
    private static func call(_ tool: String, _ args: [String], output: Bool = false, timeout: TimeInterval? = nil) -> (out: String, error: String, status: Int32)? {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = output ? out : FileHandle.nullDevice
        p.standardError = err
        guard (try? p.run()) != nil else { return nil }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        }
        let text = output ? String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
        let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (text, problem.trimmingCharacters(in: .whitespacesAndNewlines), p.terminationStatus)
    }

    /// Runs it in the background, without opening the Shortcuts app. A shortcut may take as long as it likes.
    func run(_ e: Entry) {
        Thread.detachNewThread { [tool, weak self] in
            let result = ShortcutsProvider.call(tool, ["run", e.ref])
            guard result?.status != 0 else { return }
            var problem = result?.error ?? "macOS couldn’t start it."
            if problem.hasPrefix("Error: ") { problem.removeFirst(7) }
            Log.write("a shortcut failed")
            if problem.localizedCaseInsensitiveContains("cancel") { return }  // you stopped it yourself
            DispatchQueue.main.async { self?.onFailure?(e.title, problem.isEmpty ? "It stopped without saying why." : problem) }
        }
    }

    private func edit(_ e: Entry) {
        DispatchQueue.global().async { [tool] in _ = ShortcutsProvider.call(tool, ["view", e.ref], timeout: 10) }
    }

    // MARK: Searching

    /// Every typed word must start a word of the name. Just below an app that matches as well.
    func search(_ query: String) -> [Item] {
        var q = matchWords(query)
        if q.count > 1, q[0] == Array("run".utf8) { q.removeFirst() }  // "run pomodoro"
        guard q.reduce(0, { $0 + $1.count }) >= 2 else { return [] }
        let raw = Array(q.joined(separator: [32]))
        let hits = entries.compactMap { e -> (Entry, Int)? in
            guard wordsMatch(q, e.words) else { return nil }
            return (e, max((fuzzyScore(raw, e.key) ?? 0) - 20, 45))
        }
        return hits.map { item($0.0, $0.1) }
    }

    func favorites(_ ids: [String]) -> [Item] {
        let wanted = Set(ids.filter { $0.hasPrefix("shortcut.") })
        return wanted.isEmpty ? [] : entries.filter { wanted.contains("shortcut." + $0.ref) }.map { item($0, 0) }
    }

    private func item(_ e: Entry, _ score: Int) -> Item {
        let run = Action.run { [self] in self.run(e) }
        return Item(id: "shortcut." + e.ref, title: e.title, subtitle: "Run shortcut", icon: .file("/System/Applications/Shortcuts.app"),
                    score: score, action: run,
                    actions: [ItemAction("Run", run), ItemAction("Edit", .run { [self] in edit(e) })])
    }
}
