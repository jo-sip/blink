import Foundation

struct SearchEngine: Codable, Equatable, Hashable {
    var keyword: String
    var name: String
    var url: String  // {query} is replaced
    /// Open in this app (e.g. "Google Chrome") instead of the default browser.
    var app: String? = nil
}

/// Where Blink keeps its files. BLINK_CONFIG_DIR / BLINK_DATA_DIR point tests and the smoke script
/// at throwaway folders so they never touch your real config, pins or usage history.
enum Paths {
    static let config: URL = {
        if let dir = ProcessInfo.processInfo.environment["BLINK_CONFIG_DIR"] { return URL(fileURLWithPath: dir) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/blink")
    }()

    static let data: URL = {
        if let dir = ProcessInfo.processInfo.environment["BLINK_DATA_DIR"] { return URL(fileURLWithPath: dir) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Blink")
    }()
}

struct FilesConfig: Codable, Equatable {
    /// Folders to search (everything beneath them).
    var scopes = ["~"]
    /// Folder names to skip anywhere in a path.
    var excludes = ["Library", "node_modules", ".git", ".Trash"]
    /// Also show file matches under apps for ordinary queries (3+ characters).
    var includeInDefaultResults = false
    var defaultResultsLimit = 5
    /// Also find documents, screenshots and pictures by the words inside them.
    var searchContents = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FilesConfig()
        scopes = try c.decodeIfPresent([String].self, forKey: .scopes) ?? d.scopes
        excludes = try c.decodeIfPresent([String].self, forKey: .excludes) ?? d.excludes
        includeInDefaultResults = try c.decodeIfPresent(Bool.self, forKey: .includeInDefaultResults) ?? d.includeInDefaultResults
        searchContents = try c.decodeIfPresent(Bool.self, forKey: .searchContents) ?? d.searchContents
        defaultResultsLimit = try c.decodeIfPresent(Int.self, forKey: .defaultResultsLimit) ?? d.defaultResultsLimit
    }
}

struct ClipboardConfig: Codable, Equatable {
    var enabled = true
    /// Its code: "v" then Tab (or a space) searches clipboard history.
    var keyword = "v"
    /// Opens Blink straight into clipboard history.
    var hotkey = "cmd+option+c"
    var maxItems = 200
    /// Read the words in copied images (on this Mac), so you can search for them.
    var readImages = true
    /// Never record copies made in these apps (bundle identifiers).
    var ignoreApps = ["com.1password.1password", "com.agilebits.onepassword7", "com.apple.keychainaccess",
                      "com.bitwarden.desktop", "com.lastpass.LastPass", "com.apple.Passwords"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ClipboardConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        keyword = try c.decodeIfPresent(String.self, forKey: .keyword) ?? d.keyword
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        maxItems = try c.decodeIfPresent(Int.self, forKey: .maxItems) ?? d.maxItems
        readImages = try c.decodeIfPresent(Bool.self, forKey: .readImages) ?? d.readImages
        ignoreApps = try c.decodeIfPresent([String].self, forKey: .ignoreApps) ?? d.ignoreApps
    }
}

struct Config: Codable, Equatable {
    var hotkey = "cmd+space"
    var launchAtLogin = true
    /// Ask GitHub once a day whether there's a newer Blink. Off means Blink never uses the network by itself.
    var checkForUpdates = false
    var clipboard = ClipboardConfig()
    /// Most results any query returns (the list scrolls).
    var maxResults = 40
    /// Rows shown before the list scrolls.
    var visibleRows = 8
    var files = FilesConfig()
    /// Messages' code: "m" then Tab (or a space).
    var messagesKeyword = "m"
    /// Extra codes on top of each scope's own one: extra code → existing code, e.g. "msg" → "m".
    var shortcuts: [String: String] = [:]
    /// Messages files chats from people you have never replied to under "Unknown Senders"; most are spam or codes.
    var messagesIncludeUnknownSenders = false
    /// Unread messages newer than this many minutes are pinned as "Reply to …" when Blink opens (0 turns it off).
    var messagesPinMinutes = 15
    var extraAppDirs: [String] = []
    /// Show System Settings pages and what's on them ("battery health") in every search.
    var systemSettings = true
    /// Find pages you've visited, from your browsers' history, in every search.
    var webHistory = true
    /// Find your browsers' bookmarks in every search.
    var bookmarks = true
    /// Find open browser tabs and switch to them.
    var openTabs = true
    /// Find open windows, on any desktop, and switch to them.
    var openWindows = true
    /// Show shortcuts from the Shortcuts app in every search.
    var appleShortcuts = true
    /// Show Lock Screen, Sleep, Empty Trash, "quit safari" and so on.
    var systemCommands = true
    /// Other names to find an app by: app name → what you might type instead. Apps you don't have are ignored.
    var appAliases = Config.defaultAppAliases
    /// Folders that show up in every search by name (missing ones are skipped).
    var places = ["~", "~/Desktop", "~/Downloads", "~/Documents", "~/Library/Mobile Documents/com~apple~CloudDocs",
                  "/Applications", "~/Pictures", "~/Movies", "~/Music", "~/Code", "~/.Trash"]
    var searches: [SearchEngine] = [
        SearchEngine(keyword: "g", name: "Google", url: "https://www.google.com/search?q={query}"),
        SearchEngine(keyword: "c", name: "Google in Chrome", url: "https://www.google.com/search?q={query}", app: "Google Chrome"),
        SearchEngine(keyword: "yt", name: "YouTube", url: "https://www.youtube.com/results?search_query={query}"),
        SearchEngine(keyword: "gh", name: "GitHub", url: "https://github.com/search?q={query}"),
        SearchEngine(keyword: "wiki", name: "Wikipedia", url: "https://en.wikipedia.org/w/index.php?search={query}"),
    ]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? d.checkForUpdates
        clipboard = try c.decodeIfPresent(ClipboardConfig.self, forKey: .clipboard) ?? d.clipboard
        maxResults = try c.decodeIfPresent(Int.self, forKey: .maxResults) ?? d.maxResults
        visibleRows = try c.decodeIfPresent(Int.self, forKey: .visibleRows) ?? d.visibleRows
        files = try c.decodeIfPresent(FilesConfig.self, forKey: .files) ?? d.files
        messagesKeyword = try c.decodeIfPresent(String.self, forKey: .messagesKeyword) ?? d.messagesKeyword
        messagesIncludeUnknownSenders = try c.decodeIfPresent(Bool.self, forKey: .messagesIncludeUnknownSenders) ?? d.messagesIncludeUnknownSenders
        messagesPinMinutes = try c.decodeIfPresent(Int.self, forKey: .messagesPinMinutes) ?? d.messagesPinMinutes
        shortcuts = try c.decodeIfPresent([String: String].self, forKey: .shortcuts) ?? d.shortcuts
        // Files used to have a code ("f"). Extra codes someone made for it still go there.
        struct Old: Decodable { var keyword: String? }
        if let old = (try? c.decode(Old.self, forKey: .files))?.keyword {
            shortcuts = shortcuts.mapValues { $0 == old ? FilesProvider.scope : $0 }
        }
        places = try c.decodeIfPresent([String].self, forKey: .places) ?? d.places
        extraAppDirs = try c.decodeIfPresent([String].self, forKey: .extraAppDirs) ?? d.extraAppDirs
        systemSettings = try c.decodeIfPresent(Bool.self, forKey: .systemSettings) ?? d.systemSettings
        webHistory = try c.decodeIfPresent(Bool.self, forKey: .webHistory) ?? d.webHistory
        bookmarks = try c.decodeIfPresent(Bool.self, forKey: .bookmarks) ?? d.bookmarks
        openTabs = try c.decodeIfPresent(Bool.self, forKey: .openTabs) ?? d.openTabs
        openWindows = try c.decodeIfPresent(Bool.self, forKey: .openWindows) ?? d.openWindows
        appleShortcuts = try c.decodeIfPresent(Bool.self, forKey: .appleShortcuts) ?? d.appleShortcuts
        systemCommands = try c.decodeIfPresent(Bool.self, forKey: .systemCommands) ?? d.systemCommands
        appAliases = try c.decodeIfPresent([String: [String]].self, forKey: .appAliases) ?? d.appAliases
        searches = try c.decodeIfPresent([SearchEngine].self, forKey: .searches) ?? d.searches
    }

    /// Only words that the app's own name doesn't already match ("gpt" finds ChatGPT without help).
    static let defaultAppAliases: [String: [String]] = [
        "Activity Monitor": ["task manager", "processes"],
        "Amphetamine": ["caffeine", "keep awake"],
        "Apps": ["launchpad"],
        "BambuStudio": ["3d print", "slicer"],
        "Books": ["ibooks"],
        "Calendar": ["ical"],
        "ChatGPT": ["codex", "openai"],
        "Claude": ["anthropic", "cowork"],
        "Contacts": ["address book"],
        "Digital Color Meter": ["eyedropper", "color picker"],
        "Docker": ["containers"],
        "FaceTime": ["video call"],
        "Firefox": ["browser"],
        "Ghostty": ["terminal", "shell"],
        "Google Chrome": ["browser"],
        "HandBrake": ["video converter"],
        "iTerm": ["terminal", "shell"],
        "Mail": ["email"],
        "Messages": ["imessage", "sms", "texts"],
        "Microsoft Excel": ["spreadsheet"],
        "Microsoft PowerPoint": ["slides"],
        "Mission Control": ["expose"],
        "Music": ["itunes"],
        "Numbers": ["spreadsheet"],
        "Passwords": ["keychain"],
        "Photos": ["iphoto"],
        "Preview": ["pdf"],
        "QuickTime Player": ["screen recording"],
        "Reminders": ["todo"],
        "Safari": ["browser"],
        "Screenshot": ["screen recording"],
        "Surfshark": ["vpn"],
        "System Information": ["about this mac"],
        "System Settings": ["preferences", "prefs"],
        "TablePlus": ["database", "sql"],
        "Tailscale": ["vpn"],
        "Terminal": ["shell", "command line"],
        "Visual Studio Code": ["editor"],
        "Voice Memos": ["audio recorder"],
    ]

    /// Called when loading renames a scope's code (the app moves pins along with it).
    static var onKeywordRename: ((String, String) -> Void)?

    static let dir = Paths.config
    static let file = dir.appendingPathComponent("config.json")
    static let pluginsDir = dir.appendingPathComponent("plugins")

    /// Older configs had long keywords ("mes", "clip") plus short codes pointing at them ("m", "v").
    /// Now each scope has just one code, so a code that only pointed at a keyword becomes that keyword.
    /// Returns the renames (old keyword → new), so pins can follow.
    @discardableResult
    mutating func migrateCodes() -> [String: String] {
        var renames: [String: String] = [:]
        // Only the two old long defaults; anything you chose yourself is left alone.
        func fold(_ keyword: inout String, legacy: String) {
            guard keyword == legacy else { return }
            let codes = shortcuts.filter { $0.value == legacy }.keys.sorted { $0.count < $1.count }
            guard let code = codes.first else { return }
            shortcuts[code] = nil
            renames[legacy] = code
            keyword = code
            // Any other extra codes for it now point at the new one.
            for other in codes.dropFirst() { shortcuts[other] = code }
        }
        fold(&messagesKeyword, legacy: "mes")
        fold(&clipboard.keyword, legacy: "clip")
        return renames
    }

    static let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return enc
    }()

    /// Writes the config (the Settings window saves through this).
    func save() {
        try? FileManager.default.createDirectory(at: Config.dir, withIntermediateDirectories: true)
        try? Config.encoder.encode(self).write(to: Config.file, options: .atomic)
    }

    /// Loads the config, writing the defaults on first run.
    static func load() -> Config {
        let fm = FileManager.default
        try? fm.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
        let enc = Config.encoder
        if let data = try? Data(contentsOf: file) {
            do {
                var cfg = try JSONDecoder().decode(Config.self, from: data)
                for (old, new) in cfg.migrateCodes() {
                    Log.write("config: code “\(old)” is now “\(new)”")
                    Config.onKeywordRename?(old, new)
                }
                // Write back so settings added in newer versions show up in the file.
                if let out = try? enc.encode(cfg), out != data { try? out.write(to: file, options: .atomic) }
                return cfg
            } catch {
                FileHandle.standardError.write("blink: bad config.json (\(error.localizedDescription)); using defaults\n".data(using: .utf8)!)
                return Config()
            }
        }
        let cfg = Config()
        try? enc.encode(cfg).write(to: file)
        return cfg
    }
}

/// Items you pinned: shown when Blink opens, and ranked first when they match what you type.
final class Pins {
    static let shared = Pins(url: Paths.data.appendingPathComponent("pins.json"))
    private(set) var ids: [String] = []
    private let url: URL

    init(url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        self.url = url
        if let d = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([String].self, from: d) { ids = list }
    }

    /// The id a row is pinned under, or nil if that kind of row can't be pinned.
    static func key(for itemID: String) -> String? {
        if itemID.hasPrefix("mes.pin.") { return "mes." + itemID.dropFirst(8) }  // "Reply to …" is the same chat
        if itemID.hasPrefix("mes.new.") { return nil }
        for prefix in ["app.", "file.", "settings.", "shortcut.", "system.", "keyword.", "mes.", "clip."] where itemID.hasPrefix(prefix) { return itemID }
        return nil
    }

    func contains(_ key: String) -> Bool { ids.contains(key) }

    /// A scope's code changed ("mes" → "m"): keep its pin.
    func renameKeyword(_ old: String, to new: String) {
        guard let i = ids.firstIndex(of: "keyword." + old) else { return }
        ids[i] = "keyword." + new
        try? JSONEncoder().encode(ids).write(to: url, options: .atomic)
    }
    func index(_ key: String) -> Int? { ids.firstIndex(of: key) }

    func toggle(_ key: String) {
        if let i = ids.firstIndex(of: key) { ids.remove(at: i) } else { ids.append(key) }
        try? JSONEncoder().encode(ids).write(to: url, options: .atomic)
        Log.write("pins: \(ids.count) pinned")
    }
}
