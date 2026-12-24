import AppKit
import ApplicationServices
import Combine
import Contacts
import SwiftUI

/// What macOS lets Blink do right now.
struct Permissions: Equatable {
    var messages = false
    var contacts = false
    var pasting = false

    /// Only looks; never makes macOS ask.
    static func current() -> Permissions {
        let db = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        let fd = open(db, O_RDONLY)
        if fd >= 0 { close(fd) }
        return Permissions(messages: fd >= 0, contacts: CNContactStore.authorizationStatus(for: .contacts) == .authorized,
                           pasting: AXIsProcessTrusted())
    }

    static func askForAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
}

/// First-run guide, also under the menu bar icon. Every permission is optional and says what it's for.
struct WelcomeView: View {
    @ObservedObject var model: SettingsModel
    let conflict: (String) -> Bool
    let done: () -> Void
    @State private var allowed = Permissions.current()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Blink").font(.title2.bold())
                    Text("Press \(HotKey.display(model.config.hotkey)), type a few letters, press ↩.").foregroundColor(.secondary)
                }
            }.padding([.horizontal, .top], 24).padding(.bottom, 6)
            Form {
                Section {
                    if conflict(model.config.hotkey) {
                        row("⌘Space still opens Spotlight", "Untick “Show Spotlight search” in Keyboard Shortcuts → Spotlight, or use another shortcut.", ok: false) {
                            Button("Use ⌥Space") { model.config.hotkey = "option+space" }
                            Button("Open Settings") { open("com.apple.Keyboard-Settings.extension") }
                        }
                    } else {
                        row("Shortcut", "Opens Blink from anywhere.", ok: true) {
                            ShortcutRecorder(spec: $model.config.hotkey, suspend: model.suspendHotkeys)
                        }
                    }
                }
                Section("Optional: turn on what you want") {
                    row("Messages, and pages you’ve visited", "Full Disk Access. Conversations, browser history and bookmarks are only read, on this Mac.", ok: allowed.messages) {
                        Button("Open Settings") { open("com.apple.preference.security?Privacy_AllFiles") }
                    }
                    row("Show names and photos", "Contacts.", ok: allowed.contacts) {
                        Button("Allow…") {
                            if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                                CNContactStore().requestAccess(for: .contacts) { _, _ in }
                            } else { open("com.apple.preference.security?Privacy_Contacts") }
                        }
                    }
                    row("Switch to open windows, and paste from clipboard history", "Accessibility. Without it, entries are copied, ready for ⌘V.", ok: allowed.pasting) {
                        Button("Allow…") {
                            Permissions.askForAccessibility()
                        }
                    }
                }
                Section {
                    Toggle("Open Blink when you log in", isOn: $model.config.launchAtLogin)
                    Toggle("Check GitHub for new versions once a day", isOn: $model.config.checkForUpdates)
                }
            }.formStyle(.grouped)
            HStack {
                Text("You can come back to this from the ⚡ menu.").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("Start Using Blink", action: done).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 24).padding(.bottom, 20).padding(.top, 8)
        }
        .frame(width: 560, height: 550)
        .onReceive(tick) { _ in allowed = Permissions.current() }
    }

    private func row<Buttons: View>(_ title: String, _ detail: String, ok: Bool, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").font(.title3).foregroundColor(ok ? .green : .secondary)
                .accessibilityLabel(ok ? "On" : "Off")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if !ok || title == "Shortcut" { buttons() }
        }
    }

    private func open(_ page: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + page)!) }
}

final class WelcomeWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(model: SettingsModel, conflict: @escaping (String) -> Bool, done: @escaping () -> Void) {
        let w = window ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 550), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Welcome to Blink"
            w.isReleasedWhenClosed = false
            w.delegate = self
            window = w
            return w
        }()
        w.contentViewController = NSHostingController(rootView: WelcomeView(model: model, conflict: conflict) { [weak self] in
            self?.window?.close()
            done()
        })
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// Drops the view, and with it the once-a-second look at permissions.
    func windowWillClose(_ notification: Notification) { window?.contentViewController = nil }
}
