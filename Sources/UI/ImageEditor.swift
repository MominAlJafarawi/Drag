import AppKit

/// One window for three hands-on jobs: crop, cover (redact) and draw on an image.
final class ImageEditor: NSObject, NSWindowDelegate {
    enum Mode { case crop, redact, annotate }
    private static var open: [ImageEditor] = []

    let source: URL
    let mode: Mode
    let image: CGImage
    private var window: NSWindow!
    private let canvas: EditorCanvas
    private let styleControl = NSPopUpButton()
    private let aspectControl = NSPopUpButton()
    private let colorControl = NSSegmentedControl()
    private let toolControl = NSSegmentedControl()
    private let sizeLabel = NSTextField(labelWithString: "")

    static let colors: [NSColor] = [
        NSColor(red: 0.94, green: 0.27, blue: 0.23, alpha: 1), NSColor(red: 0.98, green: 0.78, blue: 0.18, alpha: 1),
        NSColor(red: 0.37, green: 0.83, blue: 0.64, alpha: 1), NSColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 1),
        .white, .black,
    ]

    static func show(_ url: URL, mode: Mode) throws {
        let e = try ImageEditor(url, mode: mode)
        open.append(e)
        e.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private init(_ url: URL, mode: Mode) throws {
        source = url
        self.mode = mode
        image = try ImageKit.load(url)
        canvas = EditorCanvas(image: image, mode: mode)
        super.init()
        buildWindow()
    }

    private var title: String {
        switch mode {
        case .crop: return T("قص الصورة", "Crop image")
        case .redact: return T("تعتيم أجزاء", "Cover parts")
        case .annotate: return T("رسم وكتابة", "Draw & write")
        }
    }

    private func buildWindow() {
        let vf = NSScreen.withMouse().visibleFrame
        let w = min(1200, vf.width * 0.8), h = min(860, vf.height * 0.85)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "\(title) · \(source.lastPathComponent)"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.nsInk
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 640, height: 480)

        let bar = NSStackView()
        bar.spacing = 10
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        switch mode {
        case .crop:
            aspectControl.addItems(withTitles: [T("حر", "Free"), "1:1", "4:5", "9:16", "16:9", "3:2"])
            aspectControl.target = self
            aspectControl.action = #selector(aspectChanged)
            bar.addArrangedSubview(label(T("النسبة", "Ratio")))
            bar.addArrangedSubview(aspectControl)
            bar.addArrangedSubview(sizeLabel)
        case .redact:
            styleControl.addItems(withTitles: [T("مربعات", "Pixelate"), T("تغبيش", "Blur"), T("أسود", "Black")])
            styleControl.target = self
            styleControl.action = #selector(styleChanged)
            bar.addArrangedSubview(label(T("الطريقة", "Style")))
            bar.addArrangedSubview(styleControl)
            bar.addArrangedSubview(button(T("لاقي الوجوه", "Find faces"), #selector(findFaces)))
            bar.addArrangedSubview(button(T("لاقي النصوص", "Find text"), #selector(findText)))
            bar.addArrangedSubview(button(T("امسح المحدد", "Delete selected"), #selector(deleteSelected)))
        case .annotate:
            toolControl.segmentCount = 4
            for (i, s) in ["pencil.tip", "arrow.up.right", "rectangle", "textformat"].enumerated() {
                toolControl.setImage(NSImage(systemSymbolName: s, accessibilityDescription: nil), forSegment: i)
                toolControl.setWidth(36, forSegment: i)
            }
            toolControl.setToolTip(T("قلم", "Pen"), forSegment: 0)
            toolControl.setToolTip(T("سهم", "Arrow"), forSegment: 1)
            toolControl.setToolTip(T("مربع", "Box"), forSegment: 2)
            toolControl.setToolTip(T("نص", "Text"), forSegment: 3)
            toolControl.selectedSegment = 1
            toolControl.target = self
            toolControl.action = #selector(toolChanged)
            colorControl.segmentCount = Self.colors.count
            for (i, c) in Self.colors.enumerated() {
                colorControl.setImage(swatch(c), forSegment: i)
                colorControl.setWidth(30, forSegment: i)
            }
            colorControl.selectedSegment = 0
            colorControl.target = self
            colorControl.action = #selector(colorChanged)
            bar.addArrangedSubview(toolControl)
            bar.addArrangedSubview(colorControl)
            bar.addArrangedSubview(button(T("تراجع", "Undo"), #selector(undo)))
            bar.addArrangedSubview(button(T("امسح الكل", "Clear"), #selector(clearAll)))
        }
        bar.addArrangedSubview(NSView())
        bar.addArrangedSubview(button(T("إلغاء", "Cancel"), #selector(cancel)))
        let save = button(T("احفظ نسخة", "Save copy"), #selector(save))
        save.keyEquivalent = "\r"
        save.bezelColor = Theme.nsAccent
        bar.addArrangedSubview(save)

        let hint = label(hintText)
        hint.textColor = Theme.nsCream.withAlphaComponent(0.55)
        let root = NSStackView(views: [bar, canvas, hint])
        root.orientation = .vertical
        root.spacing = 0
        root.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        window.contentView = root
        canvas.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        bar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        canvas.onChange = { [weak self] in self?.updateSize() }
        updateSize()
        window.center()
        window.makeFirstResponder(canvas)
    }

    private var hintText: String {
        switch mode {
        case .crop: return T("اسحب لترسم منطقة القص، واسحب الزوايا لتكبّرها.", "Drag to draw the crop area, drag corners to resize.")
        case .redact: return T("اسحب فوق أي جزء لتخبّيه. اضغط على مربع وبعدين Delete لتمسحه.", "Drag over any part to cover it. Click a box and press Delete to remove it.")
        case .annotate: return T("اختار أداة ولون، وارسم فوق الصورة. للنص: اضغط مكان ما بدك.", "Pick a tool and colour, then draw. For text: click where it goes.")
        }
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 13, weight: .medium)
        l.textColor = Theme.nsCream
        return l
    }
    private func button(_ title: String, _ sel: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: sel)
        b.bezelStyle = .rounded
        b.controlSize = .large
        return b
    }
    private func swatch(_ c: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            NSColor.white.withAlphaComponent(0.4).setStroke(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).stroke()
            return true
        }
    }

    private func updateSize() {
        guard mode == .crop else { return }
        let r = canvas.cropRect
        sizeLabel.stringValue = r.isEmpty ? "" : "\(Int(r.width)) × \(Int(r.height)) px"
        sizeLabel.textColor = Theme.nsCream.withAlphaComponent(0.7)
    }

    @objc private func aspectChanged() {
        let ratios: [CGFloat?] = [nil, 1, 4.0 / 5, 9.0 / 16, 16.0 / 9, 3.0 / 2]
        canvas.aspect = ratios[aspectControl.indexOfSelectedItem]
    }
    @objc private func styleChanged() { canvas.redactStyle = ["pixel", "blur", "black"][styleControl.indexOfSelectedItem] }
    @objc private func toolChanged() { canvas.drawTool = toolControl.selectedSegment }
    @objc private func colorChanged() { canvas.color = Self.colors[colorControl.selectedSegment] }
    @objc private func undo() { canvas.undo() }
    @objc private func clearAll() { canvas.clearAll() }
    @objc private func deleteSelected() { canvas.deleteSelected() }
    @objc private func findFaces() { addDetected((try? VisionTools.faceRects(image)) ?? [], T("ما لقيت وجوه", "No faces found")) }
    @objc private func findText() { addDetected((try? VisionTools.textRects(image)) ?? [], T("ما لقيت نصوص", "No text found")) }

    private func addDetected(_ rects: [CGRect], _ empty: String) {
        if rects.isEmpty { NSSound.beep(); window.title = empty; return }
        canvas.addRedactions(rects)
    }

    @objc private func cancel() { window.close() }

    @objc private func save() {
        do {
            let (result, tag): (CGImage, String)
            switch mode {
            case .crop:
                guard !canvas.cropRect.isEmpty else { NSSound.beep(); return }
                // CGImage.cropping uses a top-left origin.
                let r = canvas.cropRect
                let flipped = CGRect(x: r.minX, y: CGFloat(image.height) - r.maxY, width: r.width, height: r.height).integral
                guard let c = image.cropping(to: flipped) else { throw DragError("فشل القص", "Crop failed") }
                (result, tag) = (c, "\(c.width)x\(c.height)")
            case .redact:
                guard !canvas.redactions.isEmpty else { NSSound.beep(); return }
                (result, tag) = (Redactor.apply(image, rects: canvas.redactions, style: canvas.redactStyle), "geschwaerzt")
            case .annotate:
                guard !canvas.marks.isEmpty else { NSSound.beep(); return }
                (result, tag) = (Annotator.render(image, marks: canvas.marks), "markiert")
            }
            let dest = Naming.output(for: source, ext: VisionTools.outputExt(source), tag: tag)
            Naming.release(dest)
            try ImageKit.write(result, to: dest, quality: 0.93,
                               metadata: mode == .redact ? [:] : ImageKit.metadata(source))
            JobCenter.report(title, files: [dest])
            window.close()
        } catch {
            JobCenter.report(title, error: error)
        }
    }

    func windowWillClose(_ notification: Notification) { Self.open.removeAll { $0 === self } }
}

/// A mark drawn on the image, in image pixels (origin bottom-left).
struct Mark {
    enum Kind { case pen, arrow, box, text }
    var kind: Kind
    var points: [CGPoint]
    var color: NSColor
    var text = ""
}

enum Annotator {
    static func render(_ img: CGImage, marks: [Mark]) -> CGImage {
        ImageKit.draw(width: img.width, height: img.height) { ctx in
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            draw(marks, in: ctx, scale: CGFloat(max(img.width, img.height)) / 1400)
        }
    }

    /// Draws marks into a context whose units are image pixels.
    static func draw(_ marks: [Mark], in ctx: CGContext, scale: CGFloat) {
        let lw = max(3, 6 * scale)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for m in marks {
            ctx.setStrokeColor(m.color.cgColor)
            ctx.setFillColor(m.color.cgColor)
            ctx.setLineWidth(lw)
            switch m.kind {
            case .pen:
                guard let first = m.points.first else { continue }
                ctx.move(to: first)
                for p in m.points.dropFirst() { ctx.addLine(to: p) }
                ctx.strokePath()
            case .box:
                guard m.points.count == 2 else { continue }
                ctx.stroke(rect(m.points[0], m.points[1]))
            case .arrow:
                guard m.points.count == 2 else { continue }
                let a = m.points[0], b = m.points[1]
                let angle = atan2(b.y - a.y, b.x - a.x), head = lw * 4.2
                ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
                ctx.move(to: b)
                ctx.addLine(to: CGPoint(x: b.x - head * cos(angle - .pi / 7), y: b.y - head * sin(angle - .pi / 7)))
                ctx.addLine(to: CGPoint(x: b.x - head * cos(angle + .pi / 7), y: b.y - head * sin(angle + .pi / 7)))
                ctx.closePath(); ctx.fillPath()
            case .text:
                guard let p = m.points.first, !m.text.isEmpty else { continue }
                let font = NSFont.systemFont(ofSize: 34 * scale * 1.4, weight: .bold)
                let attr = NSAttributedString(string: m.text, attributes: [
                    .font: font, .foregroundColor: m.color,
                    .strokeColor: m.color == .black ? NSColor.white : NSColor.black, .strokeWidth: -3,
                ])
                let line = CTLineCreateWithAttributedString(attr)
                ctx.textPosition = p
                CTLineDraw(line, ctx)
            }
        }
    }

    static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

/// The image area of the editor. Stores everything in image pixels.
final class EditorCanvas: NSView {
    let image: CGImage
    let mode: ImageEditor.Mode
    var onChange: () -> Void = {}

    var cropRect: CGRect = .zero { didSet { needsDisplay = true; onChange() } }
    var aspect: CGFloat? { didSet { if !cropRect.isEmpty { cropRect = fitAspect(cropRect, anchor: cropRect.origin) } } }
    var redactions: [CGRect] = [] { didSet { previewDirty = true; needsDisplay = true } }
    var redactStyle = "pixel" { didSet { previewDirty = true; needsDisplay = true } }
    var selected: Int? { didSet { needsDisplay = true } }
    var marks: [Mark] = [] { didSet { needsDisplay = true } }
    var drawTool = 1
    var color = ImageEditor.colors[0]

    private var dragStart: CGPoint?
    private var dragOrigin: CGRect = .zero
    private var dragKind = 0   // 0 new, 1 move, 2 resize
    private var previewDirty = true
    private var previewImage: CGImage?
    private lazy var small: CGImage = {
        let s = min(1, 1600 / CGFloat(max(image.width, image.height)))
        return s < 1 ? ImageKit.scaled(image, width: Int(CGFloat(image.width) * s), height: Int(CGFloat(image.height) * s)) : image
    }()

    init(image: CGImage, mode: ImageEditor.Mode) {
        self.image = image
        self.mode = mode
        super.init(frame: .zero)
        if mode == .crop {
            cropRect = CGRect(x: 0, y: 0, width: image.width, height: image.height).insetBy(dx: CGFloat(image.width) * 0.1, dy: CGFloat(image.height) * 0.1)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    // MARK: Coordinates

    private var imageFrame: CGRect {
        let b = bounds.insetBy(dx: 20, dy: 16)
        let s = min(b.width / CGFloat(image.width), b.height / CGFloat(image.height))
        let w = CGFloat(image.width) * s, h = CGFloat(image.height) * s
        return CGRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
    }
    private var scale: CGFloat { imageFrame.width / CGFloat(image.width) }
    private func toImage(_ p: CGPoint) -> CGPoint {
        let f = imageFrame
        return CGPoint(x: min(max((p.x - f.minX) / scale, 0), CGFloat(image.width)),
                       y: min(max((p.y - f.minY) / scale, 0), CGFloat(image.height)))
    }
    private func toView(_ r: CGRect) -> CGRect {
        let f = imageFrame
        return CGRect(x: f.minX + r.minX * scale, y: f.minY + r.minY * scale, width: r.width * scale, height: r.height * scale)
    }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let f = imageFrame
        switch mode {
        case .redact:
            if previewDirty {
                let s = CGFloat(small.width) / CGFloat(image.width)
                previewImage = Redactor.apply(small, rects: redactions.map { $0.applying(CGAffineTransform(scaleX: s, y: s)) }, style: redactStyle)
                previewDirty = false
            }
            ctx.draw(previewImage ?? small, in: f)
            for (i, r) in redactions.enumerated() {
                let v = toView(r)
                ctx.setStrokeColor(i == selected ? Theme.nsAccent.cgColor : NSColor.white.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(i == selected ? 2.5 : 1)
                ctx.stroke(v)
            }
        case .crop:
            ctx.draw(small, in: f)
            let v = toView(cropRect)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.addRect(f); ctx.addRect(v); ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(Theme.nsAccent.cgColor); ctx.setLineWidth(2); ctx.stroke(v)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.3).cgColor); ctx.setLineWidth(1)
            for i in 1...2 {
                let x = v.minX + v.width * CGFloat(i) / 3, y = v.minY + v.height * CGFloat(i) / 3
                ctx.move(to: CGPoint(x: x, y: v.minY)); ctx.addLine(to: CGPoint(x: x, y: v.maxY))
                ctx.move(to: CGPoint(x: v.minX, y: y)); ctx.addLine(to: CGPoint(x: v.maxX, y: y))
            }
            ctx.strokePath()
            ctx.setFillColor(Theme.nsAccent.cgColor)
            for c in corners(v) { ctx.fill(CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)) }
        case .annotate:
            ctx.draw(small, in: f)
            ctx.saveGState()
            ctx.translateBy(x: f.minX, y: f.minY)
            ctx.scaleBy(x: scale, y: scale)
            Annotator.draw(marks, in: ctx, scale: CGFloat(max(image.width, image.height)) / 1400)
            ctx.restoreGState()
        }
    }

    private func corners(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let pv = convert(event.locationInWindow, from: nil)
        let p = toImage(pv)
        dragStart = p
        switch mode {
        case .crop:
            let v = toView(cropRect)
            if let i = corners(v).firstIndex(where: { hypot($0.x - pv.x, $0.y - pv.y) < 14 }) {
                // Anchor is the opposite corner.
                let c = corners(cropRect)[3 - i]
                dragStart = c; dragKind = 2
            } else if v.contains(pv) {
                dragKind = 1; dragOrigin = cropRect
            } else { dragKind = 0 }
        case .redact:
            if let i = redactions.lastIndex(where: { $0.contains(p) }) {
                selected = i; dragKind = 1; dragOrigin = redactions[i]
            } else {
                selected = nil; dragKind = 0
                redactions.append(CGRect(origin: p, size: .zero))
                selected = redactions.count - 1
            }
        case .annotate:
            if drawTool == 3 { addText(at: p); dragStart = nil; return }
            let kind: Mark.Kind = [.pen, .arrow, .box][drawTool]
            marks.append(Mark(kind: kind, points: kind == .pen ? [p] : [p, p], color: color))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = toImage(convert(event.locationInWindow, from: nil))
        switch mode {
        case .crop:
            if dragKind == 1 {
                var r = dragOrigin.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
                r.origin.x = min(max(r.minX, 0), CGFloat(image.width) - r.width)
                r.origin.y = min(max(r.minY, 0), CGFloat(image.height) - r.height)
                cropRect = r
            } else {
                cropRect = fitAspect(Annotator.rect(start, p), anchor: start, toward: p)
            }
        case .redact:
            guard let i = selected else { return }
            redactions[i] = dragKind == 1 ? dragOrigin.offsetBy(dx: p.x - start.x, dy: p.y - start.y) : Annotator.rect(start, p)
        case .annotate:
            guard !marks.isEmpty else { return }
            if marks[marks.count - 1].kind == .pen { marks[marks.count - 1].points.append(p) }
            else { marks[marks.count - 1].points[1] = p }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if mode == .redact, let i = selected, redactions[i].width < 6 || redactions[i].height < 6, dragKind == 0 {
            redactions.remove(at: i); selected = nil
        }
        if mode == .crop, cropRect.width < 4 || cropRect.height < 4 {
            cropRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        }
        dragStart = nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelected() } else { super.keyDown(with: event) }
    }

    /// Keeps the chosen ratio while drawing a crop box.
    private func fitAspect(_ r: CGRect, anchor: CGPoint, toward: CGPoint? = nil) -> CGRect {
        guard let aspect else { return r }
        var w = r.width, h = r.height
        if w / max(h, 1) > aspect { w = h * aspect } else { h = w / aspect }
        let maxW = CGFloat(image.width), maxH = CGFloat(image.height)
        if w > maxW { w = maxW; h = w / aspect }
        if h > maxH { h = maxH; w = h * aspect }
        let t = toward ?? CGPoint(x: anchor.x + 1, y: anchor.y + 1)
        let x = t.x >= anchor.x ? anchor.x : anchor.x - w
        let y = t.y >= anchor.y ? anchor.y : anchor.y - h
        return CGRect(x: min(max(x, 0), maxW - w), y: min(max(y, 0), maxH - h), width: w, height: h)
    }

    private func addText(at p: CGPoint) {
        let alert = NSAlert()
        alert.messageText = T("اكتب النص", "Type the text")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: T("حط", "Add"))
        alert.addButton(withTitle: T("إلغاء", "Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        marks.append(Mark(kind: .text, points: [p], color: color, text: field.stringValue))
    }

    func addRedactions(_ rects: [CGRect]) { redactions += rects }
    func deleteSelected() { if let i = selected { redactions.remove(at: i); selected = nil } }
    func undo() { if !marks.isEmpty { marks.removeLast() } }
    func clearAll() { marks.removeAll() }
}
