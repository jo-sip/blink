import AppKit
import QuickLookUI

/// What ⌘Y shows for a row.
enum Preview: Equatable {
    case file(String)
    case text(String)
}

/// Quick Look beside the launcher. It never takes the keyboard, so you can keep typing and arrowing through rows.
final class PreviewPanel {
    private let panel: NSPanel
    private let back = NSVisualEffectView()
    private var shown: Preview?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        back.material = .hudWindow
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 18
        back.layer?.masksToBounds = true
        panel.contentView = back
    }

    var isVisible: Bool { panel.isVisible }

    /// Where it goes: right of the launcher, else left, else over the lower part of the screen below it.
    static func frame(beside l: NSRect, on screen: NSRect) -> NSRect {
        let gap: CGFloat = 10, height = min(460, screen.height - 40)
        let y = max(l.maxY - height, screen.minY + 20)
        let right = screen.maxX - l.maxX - gap * 2, left = l.minX - screen.minX - gap * 2
        if max(right, left) >= 280 {
            let w = min(max(right, left), 440)
            return NSRect(x: right >= left ? l.maxX + gap : l.minX - gap - w, y: y, width: w, height: height)
        }
        let h = max(min(l.minY - screen.minY - gap * 2, 460), 200)
        return NSRect(x: l.minX, y: max(l.minY - gap - h, screen.minY + 10), width: l.width, height: h)
    }

    func show(_ preview: Preview?, beside launcher: NSRect, on screen: NSRect) {
        panel.setFrame(PreviewPanel.frame(beside: launcher, on: screen), display: true)  // first: the content is laid out to fit
        if preview != shown || !isVisible {
            shown = preview
            fill(preview)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        guard shown != nil || isVisible else { return }
        panel.orderOut(nil)
        back.subviews.forEach { v in
            (v as? QLPreviewView)?.close()
            v.removeFromSuperview()
        }
        shown = nil
    }

    private func fill(_ preview: Preview?) {
        back.subviews.forEach { v in
            (v as? QLPreviewView)?.close()
            v.removeFromSuperview()
        }
        let view: NSView
        switch preview {
        case .file(let path) where FileManager.default.fileExists(atPath: path):
            guard let q = QLPreviewView(frame: back.bounds, style: .compact) else { return }
            q.autostarts = true
            q.previewItem = URL(fileURLWithPath: path) as NSURL
            view = q
        case .text(let text):
            let scroll = NSTextView.scrollableTextView()
            scroll.drawsBackground = false
            let t = scroll.documentView as! NSTextView
            t.isEditable = false
            t.drawsBackground = false
            t.textContainerInset = NSSize(width: 14, height: 14)
            t.font = .systemFont(ofSize: 13)
            t.textColor = Theme.text
            t.string = String(text.prefix(20_000))
            view = scroll
        default:
            let label = NSTextField(labelWithString: "No preview")
            label.textColor = Theme.secondary
            label.alignment = .center
            label.frame = NSRect(x: 0, y: back.bounds.midY - 10, width: back.bounds.width, height: 20)
            label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
            back.addSubview(label)
            return
        }
        view.frame = back.bounds.insetBy(dx: 6, dy: 6)
        view.autoresizingMask = [.width, .height]
        back.addSubview(view)
    }
}
