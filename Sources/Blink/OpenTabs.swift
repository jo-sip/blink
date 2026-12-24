import AppKit

/// A tab that is open in a browser right now.
struct OpenTab: Equatable {
    /// Bundle identifier of the browser.
    let browser: String
    let window: String
    /// Empty in Safari, which has none; there the address tells tabs apart.
    let id: String
    let title: String
    let url: String
}

/// Lists and shows browser tabs through the browsers' own scripting, which macOS asks you to allow for each.
/// Firefox has no such thing; its windows are found by title like any other app's.
enum BrowserTabs {
    static let chromium = ["com.google.Chrome", "com.google.Chrome.beta", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi"]
    static let safari = "com.apple.Safari"

    enum Access { case allowed, denied, notAsked, notRunning }

    /// Browsers that are open and whose tabs could be read. Never starts one: scripting an app that isn't open would.
    static func running() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in app.bundleIdentifier.map { chromium.contains($0) || $0 == safari } == true }
    }

    /// `ask`: let macOS ask you, which blocks until you've answered, so never on the main thread.
    static func access(_ browser: String, ask: Bool = false) -> Access {
        let target = NSAppleEventDescriptor(bundleIdentifier: browser)
        guard let desc = target.aeDesc else { return .notRunning }
        switch AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case -1744: return .notAsked  // errAEEventWouldRequireUserConsent
        default: return .notRunning
        }
    }

    /// Has macOS ask, or opens the page to change your mind on. `then` runs on the main thread.
    static func allow(_ browser: String, then: @escaping (Access) -> Void = { _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            let before = access(browser)
            let now = before == .notAsked ? access(browser, ask: true) : before
            Log.write("tabs of \(browser): \(now)")
            DispatchQueue.main.async {
                if before == .denied { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) }
                then(now)
            }
        }
    }

    // MARK: Scripts

    static func listScript(_ browser: String) -> String {
        let isSafari = browser == safari
        // Everything of a window at once: asking tab by tab takes seconds with a hundred of them.
        return """
            with timeout of 2 seconds
                tell application id "\(browser)"
                    set out to {}
                    repeat with w in windows
                        try
                            \(isSafari ? "" : "if mode of w is not \"incognito\" then ")set end of out to {(id of w) as text, \(isSafari ? "{}, name" : "id of tabs of w, title") of tabs of w, URL of tabs of w}
                        end try
                    end repeat
                    return out
                end tell
            end timeout
            """
    }

    /// Titles and addresses come from websites, so nothing in them may end the string.
    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Returns false if the tab is gone.
    static func showScript(_ tab: OpenTab) -> String {
        let isSafari = tab.browser == safari
        return """
            with timeout of 3 seconds
                tell application id "\(tab.browser)"
                    repeat with w in windows
                        if (id of w) as text is \(quoted(tab.window)) then
                            set found to \(isSafari ? "URL" : "id") of tabs of w
                            repeat with i from 1 to count of found
                                if (item i of found) as text is \(quoted(isSafari ? tab.url : tab.id)) then
                                    \(isSafari ? "set current tab of w to tab i of w" : "set active tab index of w to i")
                                    if \(isSafari ? "miniaturized" : "minimized") of w then set \(isSafari ? "miniaturized" : "minimized") of w to false
                                    set index of w to 1
                                    activate
                                    return true
                                end if
                            end repeat
                        end if
                    end repeat
                    return false
                end tell
            end timeout
            """
    }

    /// Only on AppleScript's queue. Compiling takes longer than running, so the lists are kept.
    private static var compiled: [String: NSAppleScript] = [:]

    /// nil: couldn't be read just now.
    static func list(_ browser: String) -> [OpenTab]? {
        AppleScript.wait {
            guard let script = compiled[browser] ?? NSAppleScript(source: listScript(browser)) else { return nil }
            compiled[browser] = script
            var err: NSDictionary?
            let out = script.executeAndReturnError(&err)
            if let err {
                Log.write("tabs of \(browser) couldn't be read: \(err[NSAppleScript.errorNumber] ?? "?")")
                return nil
            }
            return parse(out, browser)
        }
    }

    static func parse(_ windows: NSAppleEventDescriptor, _ browser: String) -> [OpenTab] {
        func items(_ d: NSAppleEventDescriptor?) -> [NSAppleEventDescriptor] {
            guard let d, d.numberOfItems > 0 else { return [] }
            return (1...d.numberOfItems).compactMap { d.atIndex($0) }
        }
        return items(windows).flatMap { w -> [OpenTab] in
            guard w.numberOfItems == 4, let window = w.atIndex(1)?.stringValue else { return [] }
            let ids = items(w.atIndex(2)), titles = items(w.atIndex(3)), urls = items(w.atIndex(4))
            return urls.indices.compactMap { i in
                guard let url = urls[i].stringValue, url.hasPrefix("http") else { return nil }  // not settings and new tabs
                return OpenTab(browser: browser, window: window, id: i < ids.count ? ids[i].stringValue ?? "" : "",
                               title: i < titles.count ? titles[i].stringValue ?? "" : "", url: url)
            }
        }
    }

    /// Brings the tab to the front, or opens its address if it was closed meanwhile.
    static func show(_ tab: OpenTab) {
        AppleScript.run({
            var err: NSDictionary?
            let out = NSAppleScript(source: showScript(tab))?.executeAndReturnError(&err)
            if let err { return (err[NSAppleScript.errorNumber] as? Int ?? 0, "") }
            return out?.booleanValue == true ? nil : (0, "gone")
        }) { failure in
            guard let failure else { return }
            Log.write("couldn't switch to a tab in \(tab.browser): \(failure.0) \(failure.1)")
            if let url = URL(string: tab.url) { NSWorkspace.shared.open(url) }
        }
    }
}
