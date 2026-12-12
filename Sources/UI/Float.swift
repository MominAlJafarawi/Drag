import AppKit
import QuickLookThumbnailing

/// Floats: small shelves that hold files until you drag them somewhere else.
final class FloatManager {
    static let shared = FloatManager()
    private var floats: [FloatWindow] = []

    var hasOpenFloat: Bool { floats.contains { $0.isVisible } }

    func newFloat(with urls: [URL]) {
        let f = FloatWindow()
        floats.append(f)
        f.add(urls)
        f.showNearMouse(offset: CGFloat(floats.count - 1) * 24)
    }

    func addToLast(_ urls: [URL]) {
        if let f = floats.last(where: { $0.isVisible }) { f.add(urls); f.orderFrontRegardless() } else { newFloat(with: urls) }
    }

    func closed(_ f: FloatWindow) { floats.removeAll { $0 === f } }
}

final class FloatWindow: FloatingPanel {
    private(set) var items: [URL] = []
    private let root = FloatRootView()
    private let stack = NSStackView()
    private let countLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: T("اسحب ملفات لهون", "Drop files here"))
    private let scroll = NSScrollView()
    static let width: CGFloat = 290

    init() {
        super.init(size: NSSize(width: FloatWindow.width, height: 160))
        isMovableByWindowBackground = true
        root.window_ = self
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.nsInk.cgColor
        root.layer?.cornerRadius = 14
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
        contentView = root
        build()
    }

    private func build() {
        let grip = FloatGrip(owner: self)
        countLabel.font = .systemFont(ofSize: 14, weight: .bold)
        countLabel.textColor = Theme.nsCream
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: T("سكّر", "Close"))!,
                             target: self, action: #selector(closeFloat))
        close.isBordered = false
        close.contentTintColor = Theme.nsCream.withAlphaComponent(0.6)
        close.toolTip = T("سكّر (الملفات ما بتنحذف)", "Close (files are not deleted)")
        let header = NSStackView(views: [grip, countLabel, NSView(), close])
        header.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 6, right: 12)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -6),
        ])
        scroll.documentView = doc
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = Theme.nsCream.withAlphaComponent(0.5)
        emptyLabel.alignment = .center

        let main = NSStackView(views: [header, emptyLabel, scroll])
        main.orientation = .vertical
        main.spacing = 0
        main.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(main)
        NSLayoutConstraint.activate([
            main.leadingAnchor.constraint(equalTo: root.leadingAnchor), main.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            main.topAnchor.constraint(equalTo: root.topAnchor), main.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            header.widthAnchor.constraint(equalTo: main.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: main.widthAnchor),
        ])
    }

    func add(_ urls: [URL]) {
        for u in urls where !items.contains(u) { items.append(u) }
        reload()
    }

    func remove(_ url: URL) { items.removeAll { $0 == url }; reload() }

    private func reload() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for u in items { stack.addArrangedSubview(FloatRow(url: u, owner: self)) }
        countLabel.stringValue = items.isEmpty ? "Float" : T("\(items.count) ملف", "\(items.count) file(s)")
        emptyLabel.isHidden = !items.isEmpty
        let rows = CGFloat(min(items.count, 7)) * 50
        let h = 48 + (items.isEmpty ? 70 : rows + 8)
        var f = frame
        f.origin.y += f.height - h
        f.size = NSSize(width: FloatWindow.width, height: h)
        setFrame(f, display: true, animate: isVisible)
    }

    func showNearMouse(offset: CGFloat) {
        let p = NSEvent.mouseLocation
        setFrameTopLeftPoint(NSPoint(x: p.x + 30 + offset, y: p.y + 60 - offset))
        constrainToScreen()
        orderFrontRegardless()
    }

    @objc func closeFloat() { orderOut(nil); FloatManager.shared.closed(self) }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Accepts dropped files.
final class FloatRootView: NSView {
    weak var window_: FloatWindow?
    override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }

    private func highlight(_ on: Bool) {
        layer?.borderColor = on ? Theme.nsAccent.cgColor : NSColor.white.withAlphaComponent(0.09).cgColor
        layer?.borderWidth = on ? 2 : 1
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource is FloatRow || sender.draggingSource is FloatGrip { return [] }
        highlight(true); return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlight(false)
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        window_?.add(urls)
        return !urls.isEmpty
    }
}

/// Drag handle in the header: drags every file in the Float.
final class FloatGrip: NSImageView, NSDraggingSource {
    weak var owner: FloatWindow?
    init(owner: FloatWindow) {
        self.owner = owner
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: nil)
        contentTintColor = Theme.nsAccent
        toolTip = T("اسحب من هون لتسحب كل الملفات", "Drag from here to drag all files")
        widthAnchor.constraint(equalToConstant: 22).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDragged(with event: NSEvent) {
        guard let items = owner?.items, !items.isEmpty else { return }
        let dragItems = items.enumerated().map { i, u -> NSDraggingItem in
            let d = NSDraggingItem(pasteboardWriter: u as NSURL)
            d.setDraggingFrame(NSRect(x: CGFloat(i) * 3, y: -CGFloat(i) * 3, width: 32, height: 32), contents: NSWorkspace.shared.icon(forFile: u.path))
            return d
        }
        beginDraggingSession(with: dragItems, event: event, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { [.copy, .move, .generic] }
}

/// One file in a Float: drag it out, double-click to open, right-click for more.
final class FloatRow: NSView, NSDraggingSource {
    let url: URL
    weak var owner: FloatWindow?
    private let icon = NSImageView()
    private var hover = false { didSet { layer?.backgroundColor = hover ? NSColor.white.withAlphaComponent(0.07).cgColor : .clear } }

    init(url: URL, owner: FloatWindow) {
        self.url = url
        self.owner = owner
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 48).isActive = true
        widthAnchor.constraint(equalToConstant: FloatWindow.width - 12).isActive = true

        icon.image = NSWorkspace.shared.icon(forFile: url.path)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 5
        icon.layer?.masksToBounds = true
        let name = NSTextField(labelWithString: url.lastPathComponent)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = Theme.nsCream
        name.lineBreakMode = .byTruncatingMiddle
        let exists = FileManager.default.fileExists(atPath: url.path)
        let size = NSTextField(labelWithString: exists ? formatBytes(fileSize(url)) : T("الملف انتقل أو انحذف", "File moved or deleted"))
        size.font = .systemFont(ofSize: 11)
        size.textColor = Theme.nsCream.withAlphaComponent(0.5)
        let text = NSStackView(views: [name, size])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        let row = NSStackView(views: [icon, text])
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        loadThumbnail()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func loadThumbnail() {
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 72, height: 72),
                                               scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let rep else { return }
            DispatchQueue.main.async { self?.icon.image = rep.nsImage }
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { NSWorkspace.shared.open(url) }
    }
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(icon.frame, contents: icon.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { [.copy, .move, .generic] }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: T("افتح", "Open"), action: #selector(openFile), keyEquivalent: "").target = self
        m.addItem(withTitle: T("وريني بـ Finder", "Show in Finder"), action: #selector(revealFile), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: T("شيله من Float", "Remove from Float"), action: #selector(removeFile), keyEquivalent: "").target = self
        return m
    }
    @objc private func openFile() { NSWorkspace.shared.open(url) }
    @objc private func revealFile() { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    @objc private func removeFile() { owner?.remove(url) }
}
