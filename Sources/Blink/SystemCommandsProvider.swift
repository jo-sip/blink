import AppKit

/// Things to do to the Mac itself: lock, sleep, screen saver, dark mode, empty the Trash, quit an app.
final class SystemCommandsProvider: Provider {
    let name = "System"

    struct Command {
        let id: String
        let title: () -> String
        let subtitle: String
        let symbol: String
        /// Words that find it (the title may change, so these are all of them).
        let words: [[UInt8]]
        /// What you'd call it, when that isn't the title.
        let names: [Searchable]
        let run: () -> Void

        init(_ id: String, _ title: @autoclosure @escaping () -> String, _ subtitle: String, _ symbol: String, words: String, names: [String] = [], run: @escaping () -> Void) {
            self.id = "system." + id
            self.title = title
            self.subtitle = subtitle
            self.symbol = symbol
            self.words = matchWords(words)
            self.names = names.map(Searchable.init)
            self.run = run
        }
    }

    struct Running {
        let name: String
        let path: String
        let quit: () -> Void
    }

    private let commands: [Command]
    private let running: () -> [Running]

    init(commands: [Command] = SystemCommandsProvider.builtIn, running: @escaping () -> [Running] = SystemCommandsProvider.runningApps) {
        self.commands = commands
        self.running = running
    }

    static let builtIn: [Command] = [
        Command("lock", "Lock Screen", "Lock this Mac now", "lock.fill", words: "lock screen") { afterKeysUp(lock) },
        Command("sleep", "Sleep", "Put this Mac to sleep", "moon.zzz.fill", words: "sleep") {
            afterKeysUp { launch("/usr/bin/pmset", ["sleepnow"]) }
        },
        Command("screensaver", "Start Screen Saver", "Shows it until you move the mouse", "sparkles.tv", words: "start screen saver screensaver", names: ["Screen Saver", "Screensaver"]) {
            afterKeysUp { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")) }
        },
        Command("appearance", Appearance.isDark ? "Switch to Light Mode" : "Switch to Dark Mode", "Changes how the whole Mac looks",
                "circle.lefthalf.filled", words: "switch to toggle dark light mode theme appearance", names: ["Dark Mode", "Light Mode"]) { Appearance.toggle() },
        Command("trash", "Empty Trash…", "Asks first", "trash.fill", words: "empty trash bin") { afterKeysUp(emptyTrash) },
    ]

    // MARK: Searching

    /// Rank below an app that matches as well, so "sl" is Slack before Sleep until you show you want Sleep.
    func search(_ query: String) -> [Item] {
        let q = matchWords(query)
        guard let first = q.first, q.reduce(0, { $0 + $1.count }) >= 2 else { return [] }
        var out: [Item] = []
        let raw = Array(q.joined(separator: [32]))
        for c in commands where wordsMatch(q, c.words) {
            let title = c.title()
            out.append(item(c, title, max((([Searchable(title)] + c.names).compactMap { fuzzyScore(raw, $0) }.max() ?? 0) - 10, 50)))
        }
        if first == Array("quit".utf8) {
            let rest = Array(q.dropFirst().joined(separator: [32]))
            for app in running() {
                guard let s = fuzzyScore(rest, Searchable(app.name)), rest.isEmpty || s > 0 else { continue }
                // You said "quit", so these go above anything that merely looks like it.
                out.append(Item(id: "quit." + app.path, title: "Quit " + app.name, subtitle: "Asks you about unsaved work first",
                                icon: .file(app.path), score: 500 + s, action: .run(app.quit)))
            }
        }
        return out
    }

    func favorites(_ ids: [String]) -> [Item] {
        commands.filter { ids.contains($0.id) }.map { item($0, $0.title(), 0) }
    }

    private func item(_ c: Command, _ title: String, _ score: Int) -> Item {
        Item(id: c.id, title: title, subtitle: c.subtitle, icon: .symbol(c.symbol), score: score, action: .run(c.run))
    }

    // MARK: Doing it

    /// Apps with a Dock icon, except Finder (it only restarts) and Blink itself.
    static func runningApps() -> [Running] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.bundleIdentifier != "com.apple.finder", app != .current,
                  let path = app.bundleURL?.path, let name = app.localizedName else { return nil }
            return Running(name: name, path: path) { app.terminate() }  // a normal quit, not a forced one
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Waits until ↩ is released. Letting go of it would wake the screen again, and holding it would answer an alert.
    private static func afterKeysUp(_ body: @escaping () -> Void) {
        let down = [36, 76].contains { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (down ? 0.05 : 0.3)) { down ? afterKeysUp(body) : body() }
    }

    private static func launch(_ tool: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        do { try p.run() } catch { Log.write("couldn't start \(tool)") }
    }

    /// macOS has no public call for these, so look the function up and cope if it's ever gone.
    fileprivate static func function<T>(_ name: String, in library: String, as type: T.Type) -> T? {
        guard let handle = dlopen(library, RTLD_LAZY), let f = dlsym(handle, name) else { return nil }
        return unsafeBitCast(f, to: type)
    }

    private static func lock() {
        typealias Lock = @convention(c) () -> Int32
        if let f = function("SACLockScreenImmediate", in: "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", as: Lock.self) {
            _ = f()
        } else {
            showProblem("Couldn’t lock the screen", "Press ⌃⌘Q instead.")
        }
    }

    enum Appearance {
        private static let library = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

        static var isDark: Bool { UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark" }

        static func toggle() {
            typealias Set = @convention(c) (Bool) -> Void
            if let f = function("SLSSetAppearanceThemeLegacy", in: library, as: Set.self) {
                f(!isDark)
            } else {
                showProblem("Couldn’t change the appearance", "Use System Settings → Appearance instead.")
            }
        }
    }

    private static func emptyTrash() {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
        let count = (try? FileManager.default.contentsOfDirectory(atPath: trash))?.filter { $0 != ".DS_Store" }.count ?? 0
        let alert = NSAlert()
        alert.messageText = "Empty the Trash?"
        alert.informativeText = (count > 1 ? "\(count) items" : count == 1 ? "1 item" : "Everything in the Trash")
            + " will be deleted permanently. This can’t be undone."
        alert.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AppleScript.run({ AppleScript.execute("tell application \"Finder\" to empty trash") }) { failure in
            guard let (code, message) = failure else { return Toast.show("Trash emptied") }
            Log.write("empty trash failed: \(code)")
            guard code != -128 else { return }  // cancelled in Finder
            showProblem("Couldn’t empty the Trash", code == -1743
                ? "Allow Blink to control Finder in System Settings → Privacy & Security → Automation."
                : message.isEmpty ? "Finder didn’t say why." : message)
        }
    }
}

func showProblem(_ title: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
}
