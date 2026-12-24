import AppKit

/// BLINK_MESSAGES_DB / BLINK_FAKE_CONTACTS swap in a made-up Messages database and contacts
/// (scripts/screenshots.sh uses them, so screenshots never show real conversations).
func makeMessages(_ config: Config) -> MessagesProvider {
    let env = ProcessInfo.processInfo.environment
    guard let db = env["BLINK_MESSAGES_DB"] else {
        return MessagesProvider(keyword: config.messagesKeyword, includeUnknown: config.messagesIncludeUnknownSenders,
                                pinMinutes: config.messagesPinMinutes)
    }
    let contacts = env["BLINK_FAKE_CONTACTS"]
    return MessagesProvider(keyword: config.messagesKeyword, includeUnknown: config.messagesIncludeUnknownSenders,
                            pinMinutes: config.messagesPinMinutes, dbPath: db, loadContacts: { ContactIndex.fake(from: contacts) })
}

func makeProviders(_ config: Config, clipboard: ClipboardHistory? = nil) -> (all: [Provider], apps: AppsProvider) {
    let apps = AppsProvider(extraDirs: config.extraAppDirs, aliases: config.appAliases)
    var all: [Provider] = [
        apps,
        CalculatorProvider(),
        AnswersProvider(),
        PlacesProvider(paths: config.places),
        URLProvider(),
        WebFallbackProvider(engine: config.searches.first),
        FilesRowProvider(),
        FilesProvider(config: config.files),
        makeMessages(config),
    ]
    if config.files.searchContents { all.append(ContentsProvider(config: config.files)) }
    if config.systemSettings { all.append(SystemSettingsProvider()) }
    let pages = config.webHistory || config.bookmarks ? WebPagesProvider(history: config.webHistory, bookmarks: config.bookmarks) : nil
    if config.openTabs || config.openWindows { all.append(OpenProvider(tabs: config.openTabs, windows: config.openWindows, pages: pages)) }
    if let pages { all.append(pages) }
    if config.appleShortcuts { all.append(ShortcutsProvider()) }
    if config.systemCommands { all.append(SystemCommandsProvider()) }
    if config.clipboard.enabled, let clipboard {
        let p = ClipboardProvider(keyword: config.clipboard.keyword, history: clipboard)
        all.append(p)
        if config.clipboard.readImages { all.append(ClipboardImagesProvider(p)) }
    }
    all += config.searches.map { SearchEngineProvider(engine: $0) } as [Provider]
    all += ScriptProvider.discover() as [Provider]
    all += AlfredWorkflows.discover() as [Provider]
    return (all, apps)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var launcher: Launcher!
    private var hotKey: HotKey?
    private var clipHotKey: HotKey?
    private var status: NSStatusItem!
    private var config = Config()
    private var providers: [Provider] = []
    private let settings = SettingsWindow()
    private lazy var clipboard: ClipboardHistory = {
        let h = ClipboardHistory(url: Paths.data.appendingPathComponent("clipboard.json"))
        h.keep = { Pins.shared.contains($0) }
        return h
    }()

    private let updater = Updater()
    private let welcome = WelcomeWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.installCrashHandler()
        Config.onKeywordRename = { Pins.shared.renameKeyword($0, to: $1) }
        Log.write("launched \(Bundle.main.bundlePath)")
        buildEditMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        // The Spotlight shortcut can only change in System Settings, so look when you leave it.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == "com.apple.systempreferences" { self?.updateStatusIcon() }
        }
        updater.onChange = { [weak self] in self?.updateStatusIcon() }
        let firstRun = !FileManager.default.fileExists(atPath: Config.file.path)
        reload()
        if firstRun, !CommandLine.arguments.contains("--show") { showWelcome() }
        if let i = CommandLine.arguments.firstIndex(of: "--show") {
            // Debug aid: open the launcher at startup, optionally with a query.
            let arg = CommandLine.arguments.dropFirst(i + 1).first ?? ""
            if arg == "welcome" {
                showWelcome()
            } else if arg.hasPrefix("settings") {
                openSettings(tab: arg.hasPrefix("settings:") ? String(arg.dropFirst(9)) : nil)
            } else if arg == "demo-live" {
                launcher.demoLive()
            } else if arg.hasPrefix("mode:" + FilesProvider.scope) {
                launcher.showFiles(String(arg.dropFirst(5 + FilesProvider.scope.count)))
            } else if arg.hasPrefix("mode:") {
                launcher.showMode(String(arg.dropFirst(5)))
            } else if arg.hasPrefix("actions:") {
                launcher.demoActions(String(arg.dropFirst(8)))
            } else if arg.hasPrefix("preview:") {
                launcher.demoPreview(String(arg.dropFirst(8)))
            } else if arg.hasPrefix("type:") {
                launcher.typeSequence(arg.dropFirst(5).split(separator: ",").map(String.init))
            } else if arg == "demo-prompt" { launcher.demoPrompt() } else if arg == "demo-pinned" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.launcher.demoPinned() }
            } else { launcher.show(query: arg) }
        }
    }

    @objc private func reload() {
        config = Config.load()
        clipboard.maxItems = config.clipboard.maxItems
        clipboard.ignoreApps = Set(config.clipboard.ignoreApps)
        clipboard.readsImages = config.clipboard.enabled && config.clipboard.readImages
        if config.clipboard.enabled { clipboard.start() } else { clipboard.stop() }
        let p = makeProviders(config, clipboard: clipboard)
        providers = p.all
        launcher?.hide()
        launcher = Launcher(engine: Engine(providers: p.all, maxResults: config.maxResults, globalLimit: config.files.defaultResultsLimit, aliases: config.shortcuts), maxRows: config.visibleRows)
        launcher.onOpenSettings = { [weak self] in self?.openSettings(tab: nil) }
        p.apps.onReindex = { [weak self] in self?.launcher.dataChanged() }
        p.apps.refresh()
        p.all.lazy.compactMap { $0 as? SystemSettingsProvider }.first?.refresh()
        p.all.lazy.compactMap { $0 as? WebPagesProvider }.first?.refresh()
        p.all.lazy.compactMap { $0 as? OpenProvider }.first?.onChange = { [weak self] in self?.launcher.dataChanged(unlessMoved: true) }
        if let shortcuts = p.all.lazy.compactMap({ $0 as? ShortcutsProvider }).first {
            shortcuts.onFailure = { showProblem("“\($0)” didn’t finish", $1) }
            shortcuts.refresh()
        }
        providers.lazy.compactMap { $0 as? MessagesProvider }.first?.warmUp()
        registerHotkeys()
        LaunchAtLogin.apply(config.launchAtLogin)
        updater.setAutomatic(config.checkForUpdates)
        updateStatusIcon()
    }

    private func registerHotkeys() {
        hotKey = nil  // releasing the old ones unregisters them
        clipHotKey = nil
        hotKey = HotKey(spec: config.hotkey) { [weak self] in
            Log.write("hotkey pressed")
            self?.launcher.toggle()
        }
        Log.write(hotKey != nil ? "hotkey \(config.hotkey) registered" : "hotkey \(config.hotkey) could NOT be registered")
        if config.clipboard.enabled {
            let kw = config.clipboard.keyword
            clipHotKey = HotKey(spec: config.clipboard.hotkey) { [weak self] in self?.launcher.showMode(kw) }
            if clipHotKey == nil { Log.write("clipboard hotkey \(config.clipboard.hotkey) could NOT be registered") }
        }
    }

    /// While a shortcut is being recorded in Settings, Blink's own hotkeys stand aside.
    private func suspendHotkeys(_ suspended: Bool) {
        if suspended {
            hotKey = nil
            clipHotKey = nil
        } else {
            registerHotkeys()
        }
    }

    private var settingsModel: SettingsModel?

    @objc private func openSettingsFromMenu() { openSettings(tab: nil) }

    @objc private func showWelcome() {
        welcome.show(model: makeSettingsModel(), conflict: { [weak self] in self?.hasSpotlightConflict($0) ?? false }) { [weak self] in
            self?.providers.lazy.compactMap { $0 as? MessagesProvider }.first?.warmUp()
            self?.launcher.show()
        }
    }

    private func openSettings(tab: String?) {
        launcher.hide()
        let model = makeSettingsModel()
        if let tab { model.initialTab = tab }
        settings.show(model: model)
    }

    private func makeSettingsModel() -> SettingsModel {
        let plugins = providers.compactMap { $0 as? ScriptProvider }.map { ($0.name, $0.keyword ?? "", $0.source) }
        let model = SettingsModel(
            config: config, plugins: plugins,
            apps: providers.lazy.compactMap { $0 as? AppsProvider }.first?.installed() ?? [],
            save: { [weak self] new in
                new.save()
                Log.write("settings saved")
                self?.reload()
            },
            suspendHotkeys: { [weak self] in self?.suspendHotkeys($0) },
            clearClipboard: { [weak self] in self?.clipboard.clear() },
            forgetPicks: { Usage.shared.reset() },
            importWorkflow: { [weak self] url in
                let ok = AlfredWorkflows.importFile(url)
                if ok { self?.reload() }
                return ok
            })
        settingsModel = model
        return model
    }

    @objc private func clearClipboard() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "Pinned entries are kept. This can’t be undone."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { clipboard.clear() }
    }

    private var lastConflict: Bool?

    /// Spotlight takes ⌘Space first when its own shortcut is on, so say so in the menu bar.
    private func hasSpotlightConflict(_ hotkey: String) -> Bool {
        guard let parsed = HotKey.parse(hotkey) else { return false }
        return parsed.key == 49 && parsed.mods == 256 && spotlightUsesCmdSpace()  // space, cmd
    }

    @discardableResult
    private func updateStatusIcon() -> Bool {
        let conflict = hasSpotlightConflict(config.hotkey)
        if conflict != lastConflict {
            Log.write(conflict ? "Spotlight's ⌘Space shortcut is on, so it gets the key before Blink" : "no Spotlight shortcut conflict")
            lastConflict = conflict
        }
        status.button?.image = NSImage(systemSymbolName: conflict ? "exclamationmark.triangle.fill" : "bolt.fill",
                                       accessibilityDescription: conflict ? "Blink: Spotlight is using its shortcut" : "Blink")
        return conflict
    }

    /// Built each time you open it, so it's always up to date.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let conflict = updateStatusIcon()
        menu.removeAllItems()
        if let new = updater.available {
            menu.addItem(withTitle: "Update to Blink \(new.version)…", action: #selector(offerUpdate), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        if conflict {
            menu.addItem(withTitle: "⚠︎ Spotlight is using ⌘Space, so Blink can’t. Fix…", action: #selector(openShortcuts), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        let title = hotKey != nil ? "Show Blink (\(HotKey.display(config.hotkey)))" : "Show Blink (hotkey “\(config.hotkey)” unavailable)"
        menu.addItem(withTitle: title, action: #selector(showLauncher), keyEquivalent: "").target = self
        if config.clipboard.enabled {
            menu.addItem(withTitle: "Clipboard History (\(HotKey.display(config.clipboard.hotkey)))", action: #selector(showClipboard), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",").target = self
        if config.clipboard.enabled {
            menu.addItem(withTitle: "Clear Clipboard History…", action: #selector(clearClipboard), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Welcome and Permissions…", action: #selector(showWelcome), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Config Folder", action: #selector(openConfig), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Log", action: #selector(openLog), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reload Config and Plugins", action: #selector(reload), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Blink", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func checkForUpdates() { updater.checkNow() }
    @objc private func offerUpdate() { updater.offer() }

    @objc private func showLauncher() { launcher.show() }
    @objc private func showClipboard() { launcher.showMode(config.clipboard.keyword) }
    @objc private func openConfig() { NSWorkspace.shared.open(Config.dir) }
    @objc private func openLog() { NSWorkspace.shared.open(Log.url) }
    @objc private func openShortcuts() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    /// An agent app has no visible menu bar, but cut/copy/paste shortcuts still route through the main menu.
    private func buildEditMenu() {
        let main = NSMenu()
        let item = NSMenuItem()
        main.addItem(item)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit
        NSApp.mainMenu = main
    }
}

// `Blink --query "text"` prints results without the UI; `--bench` times the per-keystroke path.
let args = CommandLine.arguments
if args.count > 2, args[1] == "--read-text" {
    ImageText.helperMain(Array(args.dropFirst(2)))
    exit(0)
}

if let i = args.firstIndex(of: "--query"), i + 1 < args.count {
    let p = makeProviders(Config.load(), clipboard: ClipboardHistory(url: Paths.data.appendingPathComponent("clipboard.json")))
    p.apps.scanNow()
    p.all.lazy.compactMap { $0 as? SystemSettingsProvider }.first?.loadNow()
    p.all.lazy.compactMap { $0 as? ShortcutsProvider }.first?.loadNow()
    p.all.lazy.compactMap { $0 as? WebPagesProvider }.first?.loadNow()
    p.all.lazy.compactMap { $0 as? OpenProvider }.first?.loadNow()
    let cfg = Config.load()
    let engine = Engine(providers: p.all, maxResults: cfg.maxResults, globalLimit: cfg.files.defaultResultsLimit, aliases: cfg.shortcuts)
    let start = DispatchTime.now()
    let results = engine.resultsSync(args[i + 1])
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    for r in results { print("\(r.score)\t\(r.title)\t\(r.badge ?? "")\t\(r.subtitle)") }
    FileHandle.standardError.write(String(format: "%d results in %.3f ms\n", results.count, ms).data(using: .utf8)!)
    if args.contains("--bench") {
        let runs = 2000
        let t = DispatchTime.now()
        for _ in 0..<runs { _ = engine.resultsSync(args[i + 1]) }
        let each = Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1_000 / Double(runs)
        FileHandle.standardError.write(String(format: "bench: %.1f µs per query\n", each).data(using: .utf8)!)
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
