import AppKit

/// Looks for a newer release on GitHub, and installs it with the same script as the README's one-liner.
/// This is the only thing in Blink that uses the network. It runs when you ask, or daily if you turn that on.
final class Updater {
    struct Release: Equatable { let version: String; let page: URL }

    /// Tests point these at local files.
    private static let env = ProcessInfo.processInfo.environment
    private static let feed = URL(string: env["BLINK_UPDATE_FEED"] ?? "https://api.github.com/repos/jo-sip/blink/releases/latest")!

    private(set) var available: Release?
    var onChange: (() -> Void)?
    private var scheduler: NSBackgroundActivityScheduler?
    private var installing = false

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// 0.10.0 is newer than 0.9.1; "v" in front is fine.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            (s.hasPrefix("v") ? String(s.dropFirst()) : s).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let (l, r) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if l != r { return l > r }
        }
        return false
    }

    static func parse(_ data: Data) -> Release? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = d["tag_name"] as? String,
              let page = (d["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, page: page)
    }

    /// Daily, when macOS finds it convenient.
    func setAutomatic(_ on: Bool) {
        scheduler?.invalidate()
        scheduler = nil
        guard on else { return }
        let s = NSBackgroundActivityScheduler(identifier: "dev.local.blink.update")
        s.interval = 86_400
        s.tolerance = 21_600
        s.repeats = true
        s.schedule { [weak self] done in
            self?.check { _ in done(.finished) }
        }
        scheduler = s
    }

    /// `then` runs on the main thread: whether the check worked.
    func check(then: @escaping (Bool) -> Void) {
        var request = URLRequest(url: Updater.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Blink", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: request) { data, _, _ in
            let found = data.flatMap(Updater.parse)
            DispatchQueue.main.async {
                self.available = found.flatMap { Updater.isNewer($0.version, than: Updater.current) ? $0 : nil }
                self.onChange?()
                then(found != nil)
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    /// Menu bar → Check for Updates…
    func checkNow() {
        check { [weak self] worked in
            guard let self else { return }
            if self.available != nil { self.offer() } else if worked {
                showProblem("Blink is up to date", "You have version \(Updater.current), the latest.")
            } else {
                showProblem("Couldn’t check for updates", "GitHub didn’t answer. Try again in a while.")
            }
        }
    }

    func offer() {
        guard let release = available, !installing else { return }
        let alert = NSAlert()
        alert.messageText = "Blink \(release.version) is available"
        alert.informativeText = "You have \(Updater.current). Blink downloads the new version from GitHub, checks it, and restarts. macOS may ask for Blink’s permissions again."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "What’s New")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: install()
        case .alertSecondButtonReturn: NSWorkspace.shared.open(release.page)
        default: break
        }
    }

    /// Hands over to the bundled install script, which outlives Blink: it quits this copy, replaces it and opens it.
    func install() {
        let app = Bundle.main.bundleURL
        guard let script = Bundle.main.path(forResource: "install", ofType: "sh"), app.lastPathComponent == "Blink.app" else {
            if let page = available?.page { NSWorkspace.shared.open(page) }
            return
        }
        installing = true
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Blink-update.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script]
        p.environment = Updater.env.merging(["BLINK_INSTALL_DIR": app.deletingLastPathComponent().path]) { $1 }
        p.standardInput = FileHandle.nullDevice
        if let h = try? FileHandle(forWritingTo: log) {
            p.standardOutput = h
            p.standardError = h
        }
        p.terminationHandler = { p in
            // Still here, so it stopped before replacing anything.
            DispatchQueue.main.async {
                self.installing = false
                guard p.terminationStatus != 0 else { return }
                Log.write("update failed")
                showProblem("Couldn’t update Blink", "Nothing was changed. Details are in ~/Library/Logs/Blink-update.log.")
            }
        }
        Log.write("updating")
        do { try p.run() } catch { installing = false }
        Toast.show("Updating Blink…", symbol: "arrow.down.circle.fill")
    }
}
