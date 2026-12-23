import AppKit

/// A short confirmation where the launcher was ("Copied"), for things that would otherwise finish without a word.
enum Toast {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?

    static func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = Theme.text
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemGreen
        icon.symbolConfiguration = .init(pointSize: 17, weight: .semibold)
        let row = NSStackView(views: [icon, label])
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 11, left: 16, bottom: 11, right: 18)
        let size = row.fittingSize
        let back = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        back.material = .hudWindow
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = size.height / 2
        back.layer?.masksToBounds = true
        row.frame = back.bounds
        back.addSubview(row)

        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .modalPanel
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = p
            return p
        }()
        p.contentView = back
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        p.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.maxY - vf.height * 0.22 - size.height, width: size.width, height: size.height), display: true)
        p.alphaValue = 1
        p.orderFrontRegardless()
        announce(text)

        hide?.cancel()
        let work = DispatchWorkItem {
            guard !Theme.reduceMotion else { p.orderOut(nil); return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; p.animator().alphaValue = 0 }, completionHandler: {
                if p.alphaValue == 0 { p.orderOut(nil) }
            })
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }
}

/// Says something through VoiceOver, when it's on.
func announce(_ text: String) {
    guard NSWorkspace.shared.isVoiceOverEnabled, !text.isEmpty else { return }
    NSAccessibility.post(element: NSApp.mainWindow ?? NSApp as Any, notification: .announcementRequested,
                         userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
