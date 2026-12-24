import AppKit
import UniformTypeIdentifiers

private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class RowView: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.selection.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 12, yRadius: 12).fill()
    }
}

/// Chat-style history shown under the bar while replying.
private final class TranscriptView: NSStackView {
    private let maxBubble: CGFloat = 430

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 5
        edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 14, right: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ messages: [ContextMessage]) {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for m in messages {
            let label = NSTextField(wrappingLabelWithString: "")
            let text = NSMutableAttributedString()
            let color: NSColor = m.fromMe ? .white : .labelColor
            if let sender = m.sender {
                text.append(NSAttributedString(string: sender + "  ", attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor]))
            }
            text.append(NSAttributedString(string: m.text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color]))
            label.attributedStringValue = text
            label.maximumNumberOfLines = 3
            label.lineBreakMode = .byTruncatingTail
            label.preferredMaxLayoutWidth = maxBubble - 20
            label.isSelectable = false
            label.translatesAutoresizingMaskIntoConstraints = false

            let bubble = NSView()
            bubble.wantsLayer = true
            bubble.layer?.cornerRadius = 11
            bubble.layer?.backgroundColor = (m.fromMe ? NSColor.systemBlue : NSColor.labelColor.withAlphaComponent(0.12)).cgColor
            bubble.translatesAutoresizingMaskIntoConstraints = false
            bubble.addSubview(label)

            let row = NSView()
            row.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(bubble)
            addArrangedSubview(row)
            if m.fromMe {
                bubble.layer?.backgroundColor = (m.failed ? NSColor.systemRed : NSColor.systemBlue)
                    .withAlphaComponent(m.status == "Sending…" ? 0.6 : 1).cgColor
            }
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 5),
                label.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -5),
                label.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 10),
                label.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -10),
                bubble.topAnchor.constraint(equalTo: row.topAnchor),
                bubble.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                bubble.widthAnchor.constraint(lessThanOrEqualToConstant: maxBubble),
                m.fromMe ? bubble.trailingAnchor.constraint(equalTo: row.trailingAnchor)
                         : bubble.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                row.widthAnchor.constraint(equalTo: widthAnchor),
            ])
            if let status = m.status {
                let note = NSTextField(labelWithString: status)
                note.font = .systemFont(ofSize: 11, weight: .medium)
                note.textColor = m.failed ? .systemRed : Theme.secondary
                note.alignment = .right
                note.translatesAutoresizingMaskIntoConstraints = false
                addArrangedSubview(note)
                note.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
                setCustomSpacing(2, after: row)
            }
        }
    }
}

/// The picture for an icon, and whether it should be drawn as a circle (contact photos).
func resolveIcon(_ icon: Icon) -> (image: NSImage?, tint: NSColor?, round: Bool) {
    switch icon {
    case .none:
        return (nil, nil, false)
    case .file(let path):
        return (IconCache.file(path), nil, false)
    case .type(let id):
        return (IconCache.type(id), nil, false)
    case .symbol(let name):
        return (NSImage(systemSymbolName: name, accessibilityDescription: nil), Theme.secondary, false)
    case .thumbnail:  // until the small copy is ready
        return (NSImage(systemSymbolName: "photo", accessibilityDescription: nil), Theme.secondary, false)
    case .site(let key):
        if let img = SiteIcons.shared.image(key) { return (img, nil, false) }
        return (NSImage(systemSymbolName: "globe", accessibilityDescription: nil), Theme.secondary, false)
    case .contact(let id):
        if let img = ContactPhotos.shared.image(id) { return (img, nil, true) }
        return (NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil), .secondaryLabelColor, false)
    }
}

enum IconCache {
    private static var files: [String: NSImage] = [:]
    private static let thumbs: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 200
        return c
    }()
    /// A small copy, made off the main thread; nil until it's ready, then `ready` runs. A screenshot takes tens of
    /// milliseconds to decode and as many megabytes to keep.
    static func thumbnail(_ path: String, ready: @escaping () -> Void = {}) -> NSImage? {
        if let img = thumbs.object(forKey: path as NSString) { return img }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                  let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary) else { return }
            let img = NSImage(cgImage: small, size: .zero)
            DispatchQueue.main.async {
                thumbs.setObject(img, forKey: path as NSString)
                ready()
            }
        }
        return nil
    }
    static func type(_ id: String) -> NSImage {
        if let img = files["type:" + id] { return img }
        let img = NSWorkspace.shared.icon(for: UTType(id) ?? .applicationBundle)
        files["type:" + id] = img
        return img
    }
    static func file(_ path: String) -> NSImage {
        if let img = files[path] { return img }
        // Safari in /Applications is a link into the system; its icon would get an alias arrow.
        let real = path.hasSuffix(".app") ? URL(fileURLWithPath: path).resolvingSymlinksInPath().path : path
        let img = NSWorkspace.shared.icon(forFile: real)
        files[path] = img
        return img
    }
}

/// An image view that can clip to a circle.
final class IconView: NSImageView {
    private var waiting: String?

    func show(_ icon: Icon) {
        waiting = nil
        if case .thumbnail(let path) = icon {
            waiting = path
            if let img = IconCache.thumbnail(path, ready: { [weak self] in
                if self?.waiting == path { self?.show(icon) }  // unless the row shows something else by now
            }) { return set((img, nil, false), symbol: false) }
        }
        var symbol = false
        switch icon {
        case .thumbnail: symbol = true
        case .symbol(let name): symbol = !name.hasPrefix("person")  // stands in for a photo, so as big as one
        default: break
        }
        set(resolveIcon(icon), symbol: symbol)
    }

    private func set(_ r: (image: NSImage?, tint: NSColor?, round: Bool), symbol: Bool) {
        // Symbols are line drawings: at the full size of an app icon they look heavy.
        symbolConfiguration = symbol ? .init(pointSize: 19, weight: .regular) : nil
        imageScaling = symbol ? .scaleNone : .scaleProportionallyUpOrDown
        image = r.image
        contentTintColor = r.tint
        wantsLayer = true
        layer?.cornerRadius = r.round ? min(bounds.width, bounds.height) / 2 : 0
        layer?.masksToBounds = r.round
    }

    override func layout() {
        super.layout()
        if layer?.masksToBounds == true { layer?.cornerRadius = min(bounds.width, bounds.height) / 2 }
    }
}

/// Rounded label that centres its text optically (on the cap height, not the line box).
final class Pill: NSView {
    var text = "" { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var color: NSColor = .systemBlue { didSet { needsDisplay = true } }
    var textColor: NSColor = .white { didSet { needsDisplay = true } }
    var image: NSImage? { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private var imageSide: CGFloat { height - 8 }
    private let font: NSFont
    private let height: CGFloat
    private let pad: CGFloat

    init(font: NSFont, height: CGFloat, pad: CGFloat) {
        self.font = font
        self.height = height
        self.pad = pad
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var attrs: [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: textColor] }

    override var intrinsicContentSize: NSSize {
        var w = ceil((text as NSString).size(withAttributes: attrs).width) + pad * 2
        if image != nil { w += imageSide + 6 }
        return NSSize(width: max(height, w), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: min(bounds.height / 2, 8), yRadius: min(bounds.height / 2, 8)).fill()
        let size = (text as NSString).size(withAttributes: attrs)
        var textX = bounds.midX - size.width / 2
        if let image {
            let side = imageSide
            image.draw(in: NSRect(x: pad - 3, y: (bounds.height - side) / 2, width: side, height: side))
            textX = pad - 3 + side + 6
        }
        Theme.draw(text, font: font, color: textColor, x: textX, midY: bounds.midY)
    }
}

/// Table that highlights the row under the mouse as it moves.
private final class HoverTableView: NSTableView {
    var onHover: ((Int) -> Void)?
    var onRightClick: ((Int) -> Void)?
    override func rightMouseDown(with event: NSEvent) {
        let r = row(at: convert(event.locationInWindow, from: nil))
        if r >= 0 { onRightClick?(r) }
    }
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    private var lastMouse: NSPoint?

    /// Forget the pointer position, so a launcher opening under a still mouse keeps the top row.
    func resetHover() { lastMouse = NSEvent.mouseLocation }

    override func mouseMoved(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        defer { lastMouse = now }
        // macOS can send a "move" when the window appears or rows shift; only follow real pointer motion.
        guard let last = lastMouse, hypot(now.x - last.x, now.y - last.y) > 2 else { return }
        let r = row(at: convert(event.locationInWindow, from: nil))
        if r >= 0 { onHover?(r) }
    }
}

private final class ItemCell: NSTableCellView {
    private let iconView = IconView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let badge = Pill(font: .systemFont(ofSize: 11, weight: .bold), height: 18, pad: 6)
    private let pinMark = NSImageView(image: NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned") ?? NSImage())
    let hint = KeyHint()
    private var parts: [KeyHint.Part] = []
    private var alwaysHint = false
    private var shortcut: String?

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        subtitle.maximumNumberOfLines = 1
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = Theme.secondary
        subtitle.lineBreakMode = .byTruncatingTail
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let text = NSStackView(views: [title, subtitle])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        pinMark.contentTintColor = Theme.hint
        pinMark.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        let right = NSStackView(views: [hint, pinMark, badge])
        right.orientation = .horizontal
        right.spacing = 12
        right.alignment = .centerY
        right.setHuggingPriority(.required, for: .horizontal)
        for v in [iconView, text, right] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        // VoiceOver reads the row as one thing.
        for v in [iconView, title, subtitle, pinMark, badge] as [NSView] { v.setAccessibilityElement(false) }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30),
            text.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -12),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `on`: this is the row ↩ acts on, so say what it does.
    func setHighlighted(_ on: Bool) {
        hint.parts = on || alwaysHint ? parts : shortcut.map { [.init(label: "", key: $0)] } ?? []
        hint.isHidden = hint.parts.isEmpty
    }

    /// Styled text ignores the label's own way of cutting off what doesn't fit, so it has to say so itself.
    private static let oneLine: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    /// `query`: typed text to pick out in the title. `number`: its ⌘-number, in a list of actions.
    func configure(_ item: Item, query: String, number: Int? = nil) {
        let plain = NSFont.systemFont(ofSize: 15, weight: query.isEmpty ? .medium : .regular)
        let text = NSMutableAttributedString(string: item.title, attributes: [.font: plain, .foregroundColor: Theme.text, .paragraphStyle: Self.oneLine])
        for r in matchedRanges(query, in: item.title) { text.addAttribute(.font, value: NSFont.systemFont(ofSize: 15, weight: .bold), range: r) }
        title.attributedStringValue = text
        subtitle.stringValue = item.subtitle
        subtitle.isHidden = item.subtitle.isEmpty
        pinMark.isHidden = !(Pins.key(for: item.id).map(Pins.shared.contains) ?? false)
        badge.text = item.badge ?? ""
        badge.isHidden = item.badge == nil
        alwaysHint = number != nil
        if let number {
            parts = [.init(label: "", key: "⌘\(number)")]
        } else {
            parts = item.returnLabel.map { [.init(label: $0, key: "↩")] } ?? []
            if item.actions.count > 1 { parts.append(.init(label: "Actions", key: "⌘K")) }
        }
        shortcut = item.shortcut
        iconView.show(item.icon)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(item.spoken)
    }
}

final class Launcher: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let engine: Engine
    private let panel: Panel
    private let field = NSTextField()
    private let scopeIcon = IconView()
    private let modeLabel = Pill(font: .systemFont(ofSize: 15, weight: .semibold), height: 28, pad: 11)
    private let table = HoverTableView()
    private let scroll = NSScrollView()
    private var items: [Item] = []
    private let transcript = TranscriptView()
    private var prompt: Prompt?
    private var promptToken = 0
    /// The user arrowed to a row for this query, so refinements keep their selection.
    private var userMoved = false
    /// What is on screen, to skip redraws when a refinement changes nothing.
    private var signature = ""

    // Desktop (Space) switching: an open launcher follows you instead of closing.
    private var wantsOpen = false
    private var pendingHide: DispatchWorkItem?
    private var lastSpaceChange = Date.distantPast
    private var autoHiddenAt = Date.distantPast
    private var savedQuery = ""
    /// Scoped search, e.g. Messages after "m" + Tab. Holds the provider keyword.
    private var mode: String?
    private var savedMode: String?
    /// Where esc goes back to from a search in files.
    private var cameFrom: (mode: String?, query: String)?
    /// The row whose actions are listed (⌘K), and what to go back to.
    private var acting: (item: Item, query: String)?
    var onOpenSettings: (() -> Void)?
    private var keyMonitor: Any?
    private var spaceObserver: NSObjectProtocol?
    /// Row to keep highlighted across the redraw after pinning or unpinning it.
    private var reselectID: String?

    // Live reply view: messages you just sent, shown until the Messages database has them.
    private var echoes: [PendingSend] = []
    private var history: [ContextMessage] = []
    private var shownTranscript: [ContextMessage] = []
    private var liveTimer: Timer?

    private let preview = PreviewPanel()

    private let width: CGFloat = 720
    private let barHeight: CGFloat = 60
    private let rowHeight: CGFloat = 46
    /// Space between the floating search bar and the results.
    private let gap: CGFloat = 8
    /// Clear space around the glass inside the window, so the glass's own shadow isn't cut off in a straight line.
    private let margin: CGFloat = 28
    private var listPanel: NSView!
    private let maxRows: Int

    init(engine: Engine, maxRows: Int = 8) {
        self.engine = engine
        self.maxRows = min(max(maxRows, 1), 15)
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: width + 56, height: barHeight + 56),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()

        // AppKit only applies .nonactivatingPanel to the window server when the style mask is set after init.
        // Without this, showing the panel activates Blink, and macOS won't put it over a fullscreen app.
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // Liquid Glass draws its own shadow; the window's rectangular one shows as a box around the corners.
        panel.hasShadow = true
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { panel.hasShadow = false }
        #endif
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = Launcher.spaces
        panel.delegate = self

        // Two floating pieces: the search bar, and the results below it with a gap between.
        let root = NSView()
        panel.contentView = root
        /// Apple's Liquid Glass on macOS 26+, the older frosted blur before that.
        /// Returns the piece to position (outer) and the view its contents go in (inner).
        func glass(radius: CGFloat) -> (outer: NSView, inner: NSView) {
            #if compiler(>=6.2)  // Liquid Glass needs the macOS 26 SDK (Xcode 26)
            if #available(macOS 26.0, *) {
                let g = NSGlassEffectView()
                g.style = .regular
                g.cornerRadius = radius
                g.tintColor = Theme.tint
                glassViews.append(g)
                let inner = NSView()
                g.contentView = inner
                g.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(g)
                return (g, inner)
            }
            #endif
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.state = .active
            v.blendingMode = .behindWindow
            v.wantsLayer = true
            v.layer?.cornerRadius = radius
            v.layer?.masksToBounds = true
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
            let tint = NSBox()
            tint.boxType = .custom
            tint.borderWidth = 0
            tint.fillColor = Theme.tint
            tint.autoresizingMask = [.width, .height]
            v.addSubview(tint)
            return (v, v)
        }
        var glassViews: [NSView] = []
        let (barGlass, bg) = glass(radius: 22)
        let (listGlass, list) = glass(radius: 18)
        listPanel = listGlass
        listGlass.isHidden = true

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 24, weight: .light)
        field.textColor = Theme.text
        setPlaceholder("Search…")
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false

        modeLabel.isHidden = true

        scopeIcon.imageScaling = .scaleProportionallyUpOrDown
        scopeIcon.isHidden = true
        scopeIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scopeIcon.widthAnchor.constraint(equalToConstant: 34),
            scopeIcon.heightAnchor.constraint(equalToConstant: 34),
        ])
        let bar = NSStackView(views: [scopeIcon, modeLabel, field])
        bar.orientation = .horizontal
        bar.spacing = 12
        bar.alignment = .centerY
        bar.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(bar)

        let column = NSTableColumn(identifier: .init("main"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = rowHeight
        table.intercellSpacing = .zero
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.onHover = { [weak self] row in
            guard let self, row != self.table.selectedRow, row < self.items.count else { return }
            self.userMoved = true
            self.table.selectRowIndexes([row], byExtendingSelection: false)
        }

        table.onRightClick = { [weak self] row in
            guard let self, self.acting == nil, row < self.items.count else { return }
            self.table.selectRowIndexes([row], byExtendingSelection: false)
            self.openActions()
        }
        table.setAccessibilityLabel("Results")
        field.setAccessibilityLabel("Search")

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(scroll)

        transcript.translatesAutoresizingMaskIntoConstraints = false
        transcript.isHidden = true
        list.addSubview(transcript)

        NSLayoutConstraint.activate([
            barGlass.topAnchor.constraint(equalTo: root.topAnchor, constant: margin),
            barGlass.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: margin),
            barGlass.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -margin),
            barGlass.heightAnchor.constraint(equalToConstant: barHeight),
            listGlass.topAnchor.constraint(equalTo: barGlass.bottomAnchor, constant: gap),
            listGlass.leadingAnchor.constraint(equalTo: barGlass.leadingAnchor),
            listGlass.trailingAnchor.constraint(equalTo: barGlass.trailingAnchor),
            listGlass.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -margin),
            bar.topAnchor.constraint(equalTo: bg.topAnchor),
            bar.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 22),
            bar.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -22),
            transcript.topAnchor.constraint(equalTo: list.topAnchor, constant: 14),
            transcript.leadingAnchor.constraint(equalTo: list.leadingAnchor, constant: 22),
            transcript.trailingAnchor.constraint(equalTo: list.trailingAnchor, constant: -22),
            scroll.topAnchor.constraint(equalTo: list.topAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor, constant: -6),
        ])

        engine.onUpdate = { [weak self] found, refinement in
            guard let self, self.prompt == nil, self.acting == nil else { return }
            self.setItems(found, refinement: refinement)
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.spaceChanged() }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.panel.isKeyWindow else { return e }
            return self.handleKey(e) ? nil : e
        }
    }

    /// A reload replaces the launcher; the old one stops listening.
    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        panel.orderOut(nil)
        preview.hide()
    }

    // MARK: Show / hide

    var isVisible: Bool { panel.isVisible }

    /// Provider data changed underneath an open launcher.
    /// `unlessMoved`: not once you've picked a row with the arrows, which starting over would lose.
    func dataChanged(unlessMoved: Bool = false) {
        if unlessMoved, userMoved { return }
        if isVisible, prompt == nil, acting == nil { engine.requery() }
    }

    /// Open on another Space counts as closed, so the hotkey brings it here rather than hiding it.
    func toggle() { isVisible && panel.isOnActiveSpace ? hide() : show() }

    /// For screenshots: a colourful wallpaper window just behind the launcher (BLINK_BACKDROP=1).
    private var backdrop: NSWindow?
    private func placeBackdrop() {
        guard ProcessInfo.processInfo.environment["BLINK_BACKDROP"] != nil else { return }
        let f = panel.frame
        let rect = NSRect(x: f.minX - 42, y: f.maxY - 640, width: f.width + 84, height: 680)
        if backdrop == nil {
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .floating
            w.isOpaque = true
            w.ignoresMouseEvents = true
            w.contentView = NSImageView(image: NSImage(size: rect.size, flipped: false) { r in
                NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.55, blue: 0.45, alpha: 1),
                                    NSColor(srgbRed: 0.62, green: 0.38, blue: 0.95, alpha: 1),
                                    NSColor(srgbRed: 0.20, green: 0.55, blue: 0.98, alpha: 1)],
                           atLocations: [0, 0.5, 1], colorSpace: .sRGB)!.draw(in: r, angle: -30)
                for (x, y, d, c) in [(0.15, 0.75, 0.55, NSColor.systemYellow), (0.85, 0.25, 0.6, NSColor.systemTeal),
                                     (0.6, 0.85, 0.4, NSColor.systemPink)] as [(CGFloat, CGFloat, CGFloat, NSColor)] {
                    let s = r.width * d
                    NSGradient(colors: [c.withAlphaComponent(0.55), c.withAlphaComponent(0)])!
                        .draw(in: NSBezierPath(ovalIn: NSRect(x: r.width * x - s / 2, y: r.height * y - s / 2, width: s, height: s)),
                              relativeCenterPosition: .zero)
                }
                return true
            })
            backdrop = w
        }
        backdrop?.setFrame(rect, display: true)
        backdrop?.orderFront(nil)
    }

    func show() {
        wantsOpen = true
        pendingHide?.cancel()
        userMoved = false
        table.resetHover()
        signature = ""
        prompt = nil
        acting = nil
        mode = nil
        cameFrom = nil
        promptToken += 1
        transcript.isHidden = true
        updatePill()
        field.stringValue = ""
        // Last time's rows would otherwise show until the first results arrive. (Not in hide(): a desktop swipe
        // can close the launcher and bring it straight back as it was.)
        setItems([])
        engine.refresh(front: NSWorkspace.shared.frontmostApplication?.bundleURL?.path)
        runQuery()
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            let top = vf.maxY - vf.height * 0.22
            panel.setFrameOrigin(NSPoint(x: vf.midX - panel.frame.width / 2, y: top + margin - panel.frame.height))
        }
        placeBackdrop()
        rejoinActiveSpace()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    private static let spaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    /// macOS sometimes drops the panel from a fullscreen Space even though it should join every Space. It would then
    /// open where you can't see it, but still take the keyboard. Changing the collection behaviour doesn't put it
    /// back; ordering it in with .moveToActiveSpace does. That has to stay set while it's open (switching straight
    /// back undoes the move), so hide() restores joining every Space. Call this just before ordering the panel in.
    private func rejoinActiveSpace() {
        guard panel.windowNumber > 0, !panel.isOnActiveSpace else { return }
        Log.write("launcher wasn’t on the current Space; moving it here")
        if panel.isVisible { panel.orderOut(nil) }
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // The move takes a few milliseconds to register, so checking straight away would always say it failed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.panel.isVisible, !self.panel.isOnActiveSpace,
                  Date().timeIntervalSince(self.lastSpaceChange) > 0.25 else { return }
            Log.write("launcher is still off the current Space")
        }
    }

    func show(query: String) {
        show()
        if !query.isEmpty { setQuery(query) }
    }

    private let debug = ProcessInfo.processInfo.environment["BLINK_DEBUG"] != nil
    private func debugLog(_ s: String) {
        if debug { FileHandle.standardError.write("[\(field.stringValue)] \(s)\n".data(using: .utf8)!) }
    }

    func showFiles(_ query: String) {
        show(query: "")
        search(query, in: FilesProvider.scope)
    }

    /// Debug aid: opens straight into a scope, as if its short code and Tab were typed.
    func showMode(_ spec: String) {
        show()
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        enterMode(parts[0])
        guard parts.count > 1 else { return }
        for (i, q) in parts[1].split(separator: ",").enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 + 0.15 * Double(i)) { self.setQuery(String(q)) }
        }
    }

    /// Debug aid: types each query in turn, like keystrokes.
    func typeSequence(_ queries: [String], gap: Double = 0.08) {
        show()
        for (i, q) in queries.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 + gap * Double(i)) { self.setQuery(q) }
        }
    }

    /// Debug aid: searches, then lists the top row's actions.
    func demoActions(_ query: String) {
        show(query: query)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.openActions() }
    }

    /// Debug aid: searches in a scope, then previews the top row.
    func demoPreview(_ keyword: String) {
        showMode(keyword)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.showPreview() }
    }

    /// Debug aid: a pinned reply row above the usual results, for checking layout.
    func demoPinned() {
        show()
        var pin = Item(id: "demo.pin", title: "Reply to Sarah Chen", subtitle: "2m · Are we still on for Saturday?",
                       icon: .symbol("person.crop.circle.fill"), badge: "2", score: 20_000, pinned: true)
        pin.action = .prompt(Prompt(title: "Sarah Chen", placeholder: "Type a message, ↩ to send") { _ in nil })
        pin.actions = [ItemAction("Reply", pin.action), ItemAction("Open in Messages", .none), ItemAction("Contact Card", .none)]
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.setItems([pin] + self.items.filter { !$0.pinned })
            self.openActions()
        }
    }

    /// Debug aid: a live reply with made-up messages; sends "On it 🧊 see you soon" and fakes delivery.
    func demoLive() {
        show()
        let lock = NSLock()
        var log = [ContextMessage(text: "Are you still coming tonight? 🎉", fromMe: false),
                   ContextMessage(text: "Yes! Leaving work at 6", fromMe: true),
                   ContextMessage(text: "Perfect. Grab some ice on the way?", fromMe: false)]
        let prompt = Prompt(title: "Sarah Chen", placeholder: "Message Sarah Chen, ↩ to send",
                            context: { lock.lock(); defer { lock.unlock() }; return log }, live: true) { text in
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) {
                lock.lock()
                log.append(ContextMessage(text: text, fromMe: true, status: "Delivered", date: Date()))
                lock.unlock()
            }
            return nil
        }
        enter(prompt)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            self.field.stringValue = "On it 🧊 see you soon"
            self.sendLive("On it 🧊 see you soon", with: prompt)
        }
    }

    /// Debug aid: the reply view with made-up messages, for checking layout.
    func demoPrompt() {
        show()
        enter(Prompt(title: "Sarah Chen", placeholder: "Type a message, ↩ to send", context: {
            [ContextMessage(text: "Are you still coming tonight? 🎉", fromMe: false),
             ContextMessage(text: "Yes! I'll bring the long extension lead and the spare monitor, and I can pick up food on the way if you tell me what everyone wants.", fromMe: true),
             ContextMessage(text: "Perfect", fromMe: false, sender: "Sam"),
             ContextMessage(text: "See you at 2", fromMe: false)]
        }) { _ in nil })
    }

    func hide() {
        stopLive()
        engine.cancelWaiting()
        preview.hide()
        wantsOpen = false
        pendingHide?.cancel()
        pendingHide = nil
        panel.orderOut(nil)
        panel.collectionBehavior = Launcher.spaces
    }

    /// Take keyboard focus back without disturbing what has been typed.
    private func refocus() {
        wantsOpen = true
        rejoinActiveSpace()
        panel.orderFrontRegardless()
        panel.makeKey()
        if field.currentEditor() == nil {
            panel.makeFirstResponder(field)
            let end = (field.stringValue as NSString).length
            field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
        }
    }

    private func spaceChanged() {
        lastSpaceChange = Date()
        // Reopen if focus loss from the swipe already closed it a moment ago.
        guard wantsOpen || Date().timeIntervalSince(autoHiddenAt) < 1.5 else { return }
        pendingHide?.cancel()
        pendingHide = nil
        refocus()
        // The new desktop's app can grab focus as the swipe settles; take it back once more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.wantsOpen, !self.panel.isKeyWindow else { return }
            self.refocus()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        pendingHide?.cancel()
        pendingHide = nil
    }

    /// Clicking elsewhere closes the launcher, but a desktop swipe shouldn't, so wait briefly to tell them apart.
    func windowDidResignKey(_ notification: Notification) {
        guard wantsOpen, backdrop == nil else { return }  // screenshots: stay open whatever else is clicked
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wantsOpen, !self.panel.isKeyWindow else { return }
            if Date().timeIntervalSince(self.lastSpaceChange) < 1 {
                self.refocus()
            } else {
                self.hide()
                self.autoHiddenAt = Date()
            }
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    // MARK: Results

    private func setItems(_ new: [Item], refinement: Bool = false) {
        let sig = new.map { "\($0.id)\u{1}\($0.title)\u{1}\($0.subtitle)\u{1}\($0.badge ?? "")" }.joined(separator: "\u{2}")
        if refinement, sig == signature { debugLog("skip (unchanged) \(new.count)"); return }  // nothing changed: don't touch the screen
        signature = sig
        debugLog("draw \(new.count) rows\(refinement ? " (refinement)" : ""), top matches text: \(new.first.map { $0.title.lowercased().contains(field.stringValue.lowercased()) } ?? false)")

        let previous = table.selectedRow >= 0 && table.selectedRow < items.count ? items[table.selectedRow].id : nil
        items = new
        updateRows()
        if items.isEmpty {
        } else if prompt == nil, field.stringValue.isEmpty, items[0].pinned, !userMoved {
            // Pinned replies wait for ↓ (or ↩), so typing still searches.
            table.deselectAll(nil)
            // Reused row views can keep their old highlight after a reload; clear it explicitly.
            table.enumerateAvailableRowViews { rowView, _ in rowView.isSelected = false }
            table.scrollRowToVisible(0)
        } else if let id = reselectID, let row = items.firstIndex(where: { Pins.key(for: $0.id) == id || $0.id == id }) {
            reselectID = nil
            userMoved = true
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else if refinement, userMoved, let id = previous, let row = items.firstIndex(where: { $0.id == id }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
            refreshHighlights()
        } else {
            userMoved = false
            table.selectRowIndexes([0], byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        debugLog("selected row \(table.selectedRow), field empty \(field.stringValue.isEmpty), first pinned \(items.first?.pinned ?? false), moved \(userMoved)")
        resize()
        if preview.isVisible { showPreview() }
        speakSoon()
    }

    /// VoiceOver keeps reading the search field, so say what the results are once typing pauses.
    private var speech: DispatchWorkItem?
    private func speakSoon(after delay: TimeInterval = 0.4) {
        speech?.cancel()
        guard NSWorkspace.shared.isVoiceOverEnabled, isVisible || wantsOpen, prompt == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isVisible, self.prompt == nil else { return }
            announce(Launcher.spoken(self.items, row: self.actionRow))
        }
        speech = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    static func spoken(_ items: [Item], row: Int?) -> String {
        guard !items.isEmpty else { return "No results" }
        guard let row, row < items.count else { return items.count == 1 ? "1 result" : "\(items.count) results" }
        let does = items[row].returnLabel.map { ". Return: \($0)" } ?? ""
        return "\(items[row].spoken), \(row + 1) of \(items.count)\(does)"
    }

    /// Shows `items` in the rows already on screen. reloadData() would rebuild every row's views, which takes
    /// tens of milliseconds, on every keystroke.
    private func updateRows() {
        if table.numberOfRows != items.count { table.noteNumberOfRowsChanged() }
        let query = field.stringValue
        table.enumerateAvailableRowViews { _, row in
            guard row < self.items.count else { return }
            (self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ItemCell)?.configure(self.items[row], query: query, number: self.number(row))
        }
        refreshHighlights()
    }

    /// Fits the panel to its content, keeping the top edge where it is.
    private func resize() {
        let rows = min(items.count, maxRows)
        var listHeight: CGFloat = rows > 0 ? CGFloat(rows) * rowHeight + 12 : 0
        if !transcript.isHidden, rows == 0 {
            panel.contentView?.layoutSubtreeIfNeeded()
            listHeight = transcript.fittingSize.height + 14
        }
        listPanel.isHidden = listHeight == 0
        let height = barHeight + (listHeight > 0 ? gap + listHeight : 0) + margin * 2
        var f = panel.frame
        f.origin.y = f.maxY - height
        f.size.height = height
        guard f != targetFrame || f != panel.frame else { return }
        targetFrame = f
        // More rows show at once. Fewer let the edge glide up, except while you type fast: every frame costs work.
        let now = ProcessInfo.processInfo.systemUptime
        let glide = panel.isVisible && f.height < panel.frame.height - 1 && now - lastResize > 0.3 && !Theme.reduceMotion
        lastResize = now
        NSAnimationContext.runAnimationGroup { c in
            c.duration = glide ? 0.1 : 0
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if glide { panel.animator().setFrame(f, display: true) } else { panel.setFrame(f, display: true) }
        }
        panel.invalidateShadow()
    }

    /// Where the panel is, or is gliding to.
    private var targetFrame = NSRect.zero
    private var lastResize: TimeInterval = 0

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? ItemCell ?? {
            let c = ItemCell(frame: .zero)
            c.identifier = id
            return c
        }()
        cell.configure(items[row], query: field.stringValue, number: number(row))
        cell.hint.onClick = { [weak self, weak cell] part in
            guard let self, let cell else { return }
            let row = self.table.row(for: cell)
            guard row >= 0, row < self.items.count else { return }
            self.table.selectRowIndexes([row], byExtendingSelection: false)
            if part == 0 { self.activateRow(alt: false) } else { self.openActions() }
        }
        cell.setHighlighted(row == actionRow)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshHighlights()
        if preview.isVisible { showPreview() }
    }

    private func showPreview() {
        guard prompt == nil, let item = acting?.item ?? actionRow.map({ items[$0] }), let screen = panel.screen?.visibleFrame else { return preview.hide() }
        preview.show(item.preview, beside: targetFrame.insetBy(dx: margin, dy: margin), on: screen)
    }

    /// The ⌘-number of a row in a list of actions.
    private func number(_ row: Int) -> Int? {
        acting.flatMap { a in Int(items[row].id.dropFirst(7)).flatMap { $0 < 9 && a.item.actions.count > $0 ? $0 + 1 : nil } }
    }

    private func refreshHighlights() {
        let selected = actionRow
        table.enumerateAvailableRowViews { _, row in
            (self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ItemCell)?
                .setHighlighted(row == selected)
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? RowView { return reused }
        let v = RowView()
        v.identifier = id
        return v
    }

    func controlTextDidChange(_ obj: Notification) {
        if acting != nil {
            listActions()
        } else if prompt == nil {
            userMoved = false
            runQuery()
        }
    }

    // MARK: Keys

    private func handleKey(_ e: NSEvent) -> Bool {
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return false }
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(e.keyCode) {
        case 124 where mods.isDisjoint(with: [.shift, .command, .option, .control]) && caretAtEnd && acting == nil && openActions():
            return true                                          // → lists the row's actions
        case 123 where acting != nil && field.stringValue.isEmpty: closeActions(); return true  // ← back
        case 40 where mods == .command:                          // ⌘K opens and closes them
            if acting != nil { closeActions() } else { engine.whenDrawn { [weak self] in self?.openActions() } }
            return true
        case 125: move(1); return true                           // down
        case 126: move(-1); return true                          // up
        case 45 where mods == .control: move(1); return true     // ctrl+n
        case 35 where mods == .control: move(-1); return true    // ctrl+p
        case 36, 76: activate(alt: mods.contains(.command)); return true
        case 48: tab(backward: mods.contains(.shift)); return true  // tab / shift-tab
        case 53: escape(); return true
        case 51 where acting != nil && field.stringValue.isEmpty: closeActions(); return true
        case 51 where prompt == nil && mode != nil && field.stringValue.isEmpty && mods.isDisjoint(with: [.command, .option]):
            exitMode(); return true                              // backspace on empty leaves the scope
        case 3 where mods == .command:                           // ⌘F: the same words in your files, and back
            guard prompt == nil else { return true }
            if acting != nil { closeActions(redraw: false) }
            if mode == FilesProvider.scope { goBack() } else { search(field.stringValue, in: FilesProvider.scope) }
            return true
        case 43 where mods == .command:                          // ⌘, settings
            onOpenSettings?()
            return true
        case 16 where mods == .command:                          // ⌘Y previews the row
            if preview.isVisible { preview.hide() } else { engine.whenDrawn { [weak self] in self?.showPreview() } }
            return true
        case 35 where mods == .command:                          // ⌘P pins or unpins the row
            if prompt == nil {
                engine.whenDrawn { [weak self] in
                    guard let self, let item = self.acting?.item ?? self.actionRow.map({ self.items[$0] }), let key = Pins.key(for: item.id) else { return }
                    self.perform(.togglePin(key), for: item)
                }
            }
            return true
        case 18...29 where mods == .command:                     // ⌘1…⌘9
            if let d = e.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(d) {
                runQuickAction(d - 1)
                return true
            }
            return false
        default:
            // On a highlighted pinned reply, typing starts the reply rather than a search.
            if prompt == nil, acting == nil, field.stringValue.isEmpty, mods.isDisjoint(with: [.command, .control]),
               table.selectedRow >= 0, table.selectedRow < items.count, items[table.selectedRow].pinned,
               case .prompt(let p) = items[table.selectedRow].action,
               let chars = e.characters, !chars.isEmpty,
               chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) {
                enter(p)
            }
            return false  // the keystroke still lands in the field
        }
    }

    private func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        userMoved = true
        let current = table.selectedRow
        let row = current < 0 ? (delta > 0 ? 0 : items.count - 1) : (current + delta + items.count) % items.count
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        speakSoon(after: 0.05)
    }

    private func setQuery(_ text: String) {
        userMoved = false
        field.stringValue = text
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        runQuery()
    }

    /// In a scope the field holds only the search text; the engine sees "<keyword> <text>".
    private func runQuery() {
        engine.query(mode.map { $0 + " " + field.stringValue } ?? field.stringValue)
    }

    private func setPlaceholder(_ text: String) {
        field.placeholderAttributedString = Theme.placeholder(text, font: field.font)
        field.setAccessibilityLabel(text)
    }

    /// Left of the field: a picture for the scope or person when there is one, otherwise a name pill.
    private func updatePill() {
        scopeIcon.isHidden = true
        modeLabel.isHidden = true
        modeLabel.image = nil
        if let item = acting?.item {
            setPlaceholder("Actions for \(item.title)…")
            scopeIcon.show(item.icon)
            scopeIcon.isHidden = false
        } else if let p = prompt {
            setPlaceholder(p.placeholder)
            if case .contact(let id) = p.icon, ContactPhotos.shared.has(id) {
                scopeIcon.show(p.icon)
                scopeIcon.isHidden = false
            } else {
                modeLabel.text = p.title
                modeLabel.color = .systemBlue
                modeLabel.isHidden = false
            }
        } else if let kw = mode, let provider = engine.provider(keyword: kw) {
            setPlaceholder("Search \(provider.name)…")
            scopeIcon.show(provider.icon)
            scopeIcon.isHidden = false
        } else {
            setPlaceholder("Search…")
        }
    }

    private func enterMode(_ keyword: String) {
        guard engine.provider(keyword: keyword) != nil else { return }
        cameFrom = nil
        mode = keyword
        field.stringValue = ""
        updatePill()
        setQuery("")
    }

    /// Takes `text` to a scope. Esc brings back what was there.
    private func search(_ text: String, in keyword: String) {
        guard engine.provider(keyword: keyword) != nil, mode != keyword else { return }
        cameFrom = (mode, field.stringValue)
        engine.cancelWaiting()
        engine.invalidate()  // nothing from an earlier search in there
        mode = keyword
        field.stringValue = ""
        updatePill()
        setQuery(text)
    }

    private func goBack() {
        guard let from = cameFrom else { return exitMode() }
        cameFrom = nil
        mode = from.mode
        field.stringValue = ""
        updatePill()
        setQuery(from.query)
    }

    private func exitMode() {
        cameFrom = nil
        mode = nil
        updatePill()
        setQuery("")
    }

    private var caretAtEnd: Bool {
        guard let r = field.currentEditor()?.selectedRange else { return false }
        return r.length == 0 && r.location == (field.stringValue as NSString).length
    }

    /// Lists everything the highlighted row can do, to pick from or search. Returns false if there's no choice.
    @discardableResult
    private func openActions() -> Bool {
        guard prompt == nil, acting == nil, let row = actionRow, items[row].actions.count > 1 else { return false }
        engine.cancelWaiting()
        acting = (items[row], field.stringValue)
        field.stringValue = ""  // first: a new hint only shows in an empty field
        updatePill()
        listActions()
        return true
    }

    private func listActions() {
        guard let item = acting?.item else { return }
        let words = matchWords(field.stringValue)
        userMoved = true
        reselectID = nil
        table.deselectAll(nil)
        setItems(item.actions.enumerated().filter { wordsMatch(words, matchWords($1.title)) }.map { i, a in
            Item(id: "action.\(i)", title: a.title, icon: .symbol(a.symbol), action: a.action)
        })
    }

    /// Back to the results, with the same row highlighted.
    private func closeActions(redraw: Bool = true) {
        guard let was = acting else { return }
        acting = nil
        updatePill()
        field.stringValue = was.query
        field.currentEditor()?.selectedRange = NSRange(location: (was.query as NSString).length, length: 0)
        reselectID = was.item.id
        signature = ""
        if redraw { runQuery() }
    }

    /// Tab opens the highlighted row's actions, then moves down them; ↩ runs one. Rows that lead somewhere
    /// (a scope like "Messages") are entered instead.
    private func tab(backward: Bool) {
        guard prompt == nil, !items.isEmpty else { return }
        if acting != nil || backward {
            move(backward ? -1 : 1)
            return
        }
        if mode == nil, !userMoved, let kw = engine.modeProvider(for: field.stringValue)?.keyword {
            enterMode(kw)  // a typed short code: "m" → Messages
            return
        }
        guard let row = actionRow else { return move(1) }
        let item = items[row]
        switch item.action {
        case .mode(let kw): learn(item); enterMode(kw)
        case .complete(let text): setQuery(text)
        case .search(let kw, let text): search(text, in: kw)
        default: if !openActions() { move(1) }
        }
    }

    private func escape() {
        if preview.isVisible {
            preview.hide()
        } else if acting != nil {
            closeActions()
        } else if prompt != nil {
            prompt = nil
            stopLive()
            promptToken += 1
            transcript.isHidden = true
            mode = savedMode
            updatePill()
            setQuery(savedQuery)
        } else if mode != nil {
            goBack()
        } else {
            hide()
        }
    }

    @objc private func clicked() {
        if table.clickedRow >= 0 {
            table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
            activateRow(alt: false)  // the row you clicked, even if newer results are about to replace it
        }
    }

    private func activate(alt: Bool) {
        if let p = prompt {
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            if p.live {
                sendLive(text, with: p)
                return
            }
            hide()
            send(text, with: p) { [weak self] error in
                if let error { self?.showError(error, draft: text, prompt: p) } else { Toast.show("Sent to \(p.title)") }
            }
            return
        }
        engine.whenDrawn { [weak self] in self?.activateRow(alt: alt) }
    }

    private func activateRow(alt: Bool) {
        guard let row = actionRow else { return }
        let item = items[row]
        if let of = acting?.item {
            perform(item.action, for: of)
            return
        }
        perform(alt ? (item.altAction ?? item.action) : item.action, for: item)
    }

    /// The row ↩ and ⌘-numbers act on. With nothing highlighted, that's the top pinned reply.
    private var actionRow: Int? {
        let row = table.selectedRow < 0 && items.first?.pinned == true ? 0 : table.selectedRow
        return row >= 0 && row < items.count ? row : nil
    }

    private func runQuickAction(_ index: Int) {
        guard prompt == nil else { return }
        engine.whenDrawn { [weak self] in self?.quickAction(index) }
    }

    private func quickAction(_ index: Int) {
        guard let item = acting?.item ?? actionRow.map({ items[$0] }) else { return }
        if index < item.actions.count {
            perform(item.actions[index].action, for: item)
        } else if index == 0 {
            perform(item.action, for: item)
        }
    }

    private func learn(_ item: Item) { engine.picked(item, query: mode == nil ? field.stringValue : "") }

    private func perform(_ action: Action, for item: Item) {
        if acting != nil {
            // Run it as if from the row itself, with what you typed to find it back in place.
            closeActions(redraw: false)
            defer { if isVisible, prompt == nil, items.first?.id.hasPrefix("action.") == true { signature = ""; runQuery() } }
            perform(action, for: item)
            return
        }
        switch action {
        case .none:
            break
        case .open(let url):
            learn(item)
            hide()
            NSWorkspace.shared.open(url)
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            hide()
            Toast.show("Copied")
        case .run(let body):
            learn(item)
            hide()
            body()
        case .complete(let text):
            setQuery(text)
        case .prompt(let p):
            learn(item)
            enter(p)
        case .mode(let kw):
            learn(item)
            enterMode(kw)
        case .search(let kw, let text):
            search(text, in: kw)
        case .update(let body):
            body()
            reselectID = nil
            signature = ""
            runQuery()
        case .togglePin(let key):
            Pins.shared.toggle(key)
            reselectID = key
            signature = ""
            runQuery()
        }
    }

    private func enter(_ p: Prompt) {
        engine.cancelWaiting()
        preview.hide()
        savedQuery = field.stringValue
        savedMode = mode
        prompt = p
        field.stringValue = ""
        updatePill()
        transcript.set([])
        transcript.isHidden = true
        setItems([])

        promptToken += 1
        echoes = []
        history = []
        shownTranscript = []
        stopLive()
        loadHistory()
        if p.live {
            let token = promptToken
            liveTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, token == self.promptToken, self.prompt != nil, self.isVisible else { return }
                self.loadHistory()
            }
        }
    }

    private func stopLive() {
        liveTimer?.invalidate()
        liveTimer = nil
    }

    /// Fetches the conversation off the main thread and redraws it if anything changed.
    private func loadHistory() {
        guard let context = prompt?.context else { return }
        let token = promptToken
        DispatchQueue.global(qos: .userInitiated).async {
            let messages = context()
            DispatchQueue.main.async {
                guard token == self.promptToken, self.prompt != nil else { return }
                self.history = messages
                self.renderTranscript()
            }
        }
    }

    /// History plus anything just sent that the database hasn't caught up with yet.
    private func renderTranscript() {
        let (shown, remaining) = mergePendingSends(history: history, pending: echoes)
        echoes = remaining
        guard shown != shownTranscript, items.isEmpty else { return }
        if let last = shown.last, last != shownTranscript.last {
            announce((last.fromMe ? "You" : last.sender ?? prompt?.title ?? "") + ": " + last.text + (last.status.map { ", " + $0 } ?? ""))
        }
        shownTranscript = shown
        transcript.set(shown)
        transcript.isHidden = shown.isEmpty
        resize()
    }

    private func send(_ text: String, with p: Prompt, then: @escaping (String?) -> Void) {
        engine.invalidate()
        AppleScript.run({ p.submit(text).map { (0, $0) } }) { [weak self] failure in
            self?.engine.invalidate()
            then(failure?.1)
        }
    }

    /// Sends without closing: the message shows straight away as "Sending…", then its real status.
    private func sendLive(_ text: String, with p: Prompt) {
        field.stringValue = ""
        echoes.append(PendingSend(text: text, sentAt: Date()))
        renderTranscript()
        let token = promptToken
        send(text, with: p) { [weak self] error in
            guard let self else { return }
            if let error { Log.write("send failed: \(error)") }
            guard token == self.promptToken else { return }
            if let error, let i = self.echoes.lastIndex(where: { $0.text == text && $0.error == nil }) {
                self.echoes[i].error = error
            }
            self.renderTranscript()
            self.loadHistory()
        }
    }

    /// A failed send reopens the launcher with the draft intact.
    private func showError(_ message: String, draft: String, prompt p: Prompt) {
        show()
        enter(p)
        promptToken += 1  // keep the error visible instead of the history
        field.stringValue = draft
        setItems([Item(id: "error", title: "Couldn’t send", subtitle: message, icon: .symbol("exclamationmark.triangle.fill"))])
    }
}
