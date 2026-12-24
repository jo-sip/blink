import AppKit
import ApplicationServices

/// A window that is open right now, on any desktop.
struct OpenWindow: Equatable {
    let pid: pid_t
    let app: String
    let appPath: String
    let title: String
    /// Which one, among windows of this app with the same title.
    var number = 0
    /// The one you're in.
    var current = false
}

/// Lists and shows windows through each app's Window menu.
///
/// macOS only tells which windows are on the desktop you're looking at, unless an app may record the screen. The Window
/// menu has all of them, and choosing one there takes you to its desktop. Needs Accessibility, like pasting does.
enum AppWindows {
    private static let action = "makeKeyAndOrderFront:"

    private struct Found { let title: String; let isMain: Bool; let press: () -> Bool }

    private static func get<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v as? T : nil
    }

    private static func windows(of pid: pid_t) -> [Found] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)  // a hung app must not hold up the others
        guard let bar: AXUIElement = get(app, kAXMenuBarAttribute), let menus: [AXUIElement] = get(bar, kAXChildrenAttribute) else { return [] }
        // Its name depends on the language, but it's always near the end.
        for menu in menus.suffix(4).reversed() {
            guard let open: [AXUIElement] = get(menu, kAXChildrenAttribute), let list = open.first,
                  let rows: [AXUIElement] = get(list, kAXChildrenAttribute) else { continue }
            let found = rows.compactMap { row -> Found? in
                var v: CFArray?
                let names = [kAXIdentifierAttribute, kAXTitleAttribute, kAXMenuItemMarkCharAttribute] as CFArray
                guard AXUIElementCopyMultipleAttributeValues(row, names, [], &v) == .success, let got = v as? [Any], got.count == 3,
                      got[0] as? String == action, let title = got[1] as? String, !title.isEmpty else { return nil }
                return Found(title: title, isMain: got[2] as? String == "✓") { AXUIElementPerformAction(row, kAXPressAction as CFString) == .success }
            }
            if !found.isEmpty { return found }
        }
        // Apps without such a menu: at least the windows on this desktop.
        let here: [AXUIElement] = get(app, kAXWindowsAttribute) ?? []
        return here.compactMap { w in
            guard get(w, kAXSubroleAttribute) == kAXStandardWindowSubrole, let title: String = get(w, kAXTitleAttribute), !title.isEmpty else { return nil }
            return Found(title: title, isMain: get(w, kAXMainAttribute) ?? false) { AXUIElementPerformAction(w, kAXRaiseAction as CFString) == .success }
        }
    }

    struct App { let pid: pid_t; let name: String; let path: String; let isFront: Bool }

    /// Main thread.
    static func running() -> [App] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { a in
            guard a.activationPolicy == .regular, a != .current, !a.isTerminated, let name = a.localizedName, let path = a.bundleURL?.path else { return nil }
            return App(pid: a.processIdentifier, name: name, path: path, isFront: a.processIdentifier == front)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Asks all apps at once; takes as long as the slowest (about a tenth of a second).
    static func list(_ apps: [App]) -> [OpenWindow] {
        var out = [[OpenWindow]](repeating: [], count: apps.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let a = apps[i]
            var seen: [String: Int] = [:]
            let list = windows(of: a.pid).filter { !isPrivate($0.title) }.map { w -> OpenWindow in
                defer { seen[w.title, default: 0] += 1 }
                return OpenWindow(pid: a.pid, app: a.name, appPath: a.path, title: w.title, number: seen[w.title] ?? 0, current: a.isFront && w.isMain)
            }
            lock.lock()
            out[i] = list
            lock.unlock()
        }
        return out.flatMap { $0 }
    }

    static func isPrivate(_ title: String) -> Bool {
        ["(Incognito)", "InPrivate", "Private Browsing"].contains { title.contains($0) }
    }

    /// Looks the window up again (menus change), chooses it, and brings its app to the front.
    static func show(_ w: OpenWindow) {
        DispatchQueue.global(qos: .userInitiated).async {
            let same = windows(of: w.pid).filter { $0.title == w.title }
            let done = (w.number < same.count ? same[w.number] : same.first)?.press() ?? false
            if !done { Log.write("couldn't find a window of \(w.app) any more; showing the app") }
            // Blink isn't the active app itself, so macOS may ignore a plain request to make another one active.
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(w.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            DispatchQueue.main.async { NSRunningApplication(processIdentifier: w.pid)?.activate() }
        }
    }
}
