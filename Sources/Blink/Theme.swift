import AppKit

/// Colours that stay readable on glass over any wallpaper, and follow Increase Contrast and Reduce Transparency.
enum Theme {
    private static var strong: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private static func color(_ make: @escaping (_ dark: Bool) -> NSColor) -> NSColor {
        NSColor(name: nil) { make($0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) }
    }

    static let text = color { $0 ? .white : .black }
    static let secondary = color { dark in (dark ? NSColor.white : .black).withAlphaComponent(strong ? 0.95 : dark ? 0.78 : 0.72) }
    static let hint = color { dark in (dark ? NSColor.white : .black).withAlphaComponent(strong ? 0.85 : 0.7) }
    static let selection = color { dark in (dark ? NSColor.white : .black).withAlphaComponent(strong ? 0.28 : dark ? 0.16 : 0.1) }
    static let keycap = color { dark in (dark ? NSColor.white : .black).withAlphaComponent(strong ? 0.3 : 0.14) }
    /// Behind the text: the glass still shows what's under it, dimmed enough to read on.
    static let tint = color { dark in
        dark ? NSColor(white: 0.08, alpha: strong ? 0.97 : 0.5) : NSColor(white: 0.98, alpha: strong ? 0.97 : 0.55)
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func placeholder(_ text: String, font: NSFont?) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.foregroundColor: hint, .font: font ?? .systemFont(ofSize: 24, weight: .light)])
    }

    /// A line of text drawn so its capitals are centred on `midY`.
    static func draw(_ text: String, font: NSFont, color: NSColor, x: CGFloat, midY: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: x, y: midY - font.capHeight / 2)
        CTLineDraw(line, ctx)
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
}

/// "Open ↩   Actions ⌘K": what the keys do, at the end of a row. Each part can be clicked.
final class KeyHint: NSView {
    struct Part: Equatable { let label: String; let key: String }
    var parts: [Part] = [] {
        didSet { if parts != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } }
    }
    var onClick: ((Int) -> Void)?

    private static let labelFont = NSFont.systemFont(ofSize: 12)
    private static let keyFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityElement(false)  // the row says it
    }

    required init?(coder: NSCoder) { fatalError() }

    private func widths(_ p: Part) -> (label: CGFloat, key: CGFloat) {
        (p.label.isEmpty ? 0 : Theme.width(p.label, KeyHint.labelFont) + 6, max(20, Theme.width(p.key, KeyHint.keyFont) + 10))
    }

    /// Where each part starts and ends.
    private var spans: [ClosedRange<CGFloat>] {
        var x: CGFloat = 0
        return parts.map { p in
            let w = widths(p)
            defer { x += w.label + w.key + 14 }
            return x...(x + w.label + w.key)
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: spans.last?.upperBound ?? 0, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        for (p, span) in zip(parts, spans) {
            let w = widths(p)
            if !p.label.isEmpty {
                Theme.draw(p.label, font: KeyHint.labelFont, color: Theme.secondary, x: span.lowerBound, midY: bounds.midY)
            }
            let cap = NSRect(x: span.lowerBound + w.label, y: bounds.midY - 9, width: w.key, height: 18)
            Theme.keycap.setFill()
            NSBezierPath(roundedRect: cap, xRadius: 5, yRadius: 5).fill()
            Theme.draw(p.key, font: KeyHint.keyFont, color: Theme.text, x: cap.midX - Theme.width(p.key, KeyHint.keyFont) / 2, midY: bounds.midY)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        if let i = spans.firstIndex(where: { x <= $0.upperBound + 7 }) { onClick?(i) }
    }
}
