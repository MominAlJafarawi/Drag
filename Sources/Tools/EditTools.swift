import AppKit

/// Hands-on image edits (open the editor), collage and logo.
enum EditTools {
    static var all: [Tool] { [crop, redact, annotate, collage, logo] }

    static func editor(_ id: String, _ ar: String, _ en: String, _ symbol: String, _ mode: ImageEditor.Mode) -> Tool {
        Tool(id: id, wheel: .tools, ar: ar, en: en, symbol: symbol,
             accepts: { k, _ in (1...5).contains(k.count) && k.allSatisfy { $0 == .image } }, onMain: true) { inputs, _ in
            for url in inputs { try ImageEditor.show(url, mode: mode) }
            return ToolResult()
        }
    }

    static let crop = editor("edit.crop", "قص", "Crop", "crop", .crop)
    static let redact = editor("edit.redact", "تعتيم", "Cover", "eye.slash", .redact)
    static let annotate = editor("edit.annotate", "ارسم واكتب", "Draw", "pencil.tip.crop.circle", .annotate)

    // MARK: Collage

    static let collage = Tool(
        id: "img.collage", wheel: .tools, ar: "كولاج", en: "Collage", symbol: "square.grid.2x2",
        accepts: Accept.all(.image, min: 2),
        fields: [
            OptionField(key: "layout", label: T("الترتيب", "Layout"), kind: .choice([
                ("grid", T("شبكة", "Grid")), ("row", T("صف واحد", "One row")), ("column", T("عمود واحد", "One column"))]), defaultValue: "grid"),
            OptionField(key: "width", label: T("العرض", "Width"), kind: .number(min: 400, max: 8000, unit: "px"), defaultValue: "2160"),
            OptionField(key: "gap", label: T("المسافة", "Gap"), kind: .number(min: 0, max: 200, unit: "px"), defaultValue: "16"),
            OptionField(key: "hex", label: T("لون الخلفية", "Background"), kind: .text(placeholder: "#FFFFFF"), defaultValue: "#FFFFFF"),
        ]
    ) { inputs, o in
        let sorted = inputs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let images = try sorted.map(ImageKit.load)
        let out = makeCollage(images, layout: o.string("layout"), width: Int(o.number("width", 2160)),
                              gap: CGFloat(o.number("gap", 16)), bg: ImageTools.color(hex: o.string("hex")))
        let dest = Naming.output(for: sorted[0], ext: "jpg", tag: "Collage")
        try ImageKit.write(out, to: dest, quality: 0.92)
        return ToolResult(files: [dest])
    }

    static func makeCollage(_ images: [CGImage], layout: String, width: Int, gap: CGFloat, bg: CGColor) -> CGImage {
        let W = CGFloat(width)
        switch layout {
        case "row":
            // Same height for all, whole images, total width = W.
            let ratios = images.map { CGFloat($0.width) / CGFloat($0.height) }
            let h = (W - gap * CGFloat(images.count + 1)) / ratios.reduce(0, +)
            let H = h + 2 * gap
            return ImageKit.draw(width: width, height: Int(H)) { ctx in
                ctx.setFillColor(bg); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
                var x = gap
                for (img, r) in zip(images, ratios) { ctx.draw(img, in: CGRect(x: x, y: gap, width: h * r, height: h)); x += h * r + gap }
            }
        case "column":
            let w = W - 2 * gap
            let heights = images.map { w * CGFloat($0.height) / CGFloat($0.width) }
            let H = heights.reduce(0, +) + gap * CGFloat(images.count + 1)
            return ImageKit.draw(width: width, height: Int(H)) { ctx in
                ctx.setFillColor(bg); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
                var y = H - gap
                for (img, h) in zip(images, heights) { y -= h; ctx.draw(img, in: CGRect(x: gap, y: y, width: w, height: h)); y -= gap }
            }
        default:
            let cols = Int(ceil(sqrt(Double(images.count))))
            let rows = Int(ceil(Double(images.count) / Double(cols)))
            let cell = (W - gap * CGFloat(cols + 1)) / CGFloat(cols)
            let H = cell * CGFloat(rows) + gap * CGFloat(rows + 1)
            return ImageKit.draw(width: width, height: Int(H)) { ctx in
                ctx.setFillColor(bg); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
                for (i, img) in images.enumerated() {
                    let c = i % cols, r = i / cols
                    let frame = CGRect(x: gap + CGFloat(c) * (cell + gap), y: H - gap - cell - CGFloat(r) * (cell + gap), width: cell, height: cell)
                    let s = max(cell / CGFloat(img.width), cell / CGFloat(img.height))
                    let dw = CGFloat(img.width) * s, dh = CGFloat(img.height) * s
                    ctx.saveGState(); ctx.clip(to: frame)
                    ctx.draw(img, in: CGRect(x: frame.midX - dw / 2, y: frame.midY - dh / 2, width: dw, height: dh))
                    ctx.restoreGState()
                }
            }
        }
    }

    // MARK: Logo

    static let logo = Tool(
        id: "img.logo", wheel: .tools, ar: "حط اللوجو", en: "Add logo", symbol: "seal",
        accepts: Accept.all(.image),
        fields: [
            OptionField(key: "logo", label: T("ملف اللوجو (PNG شفاف أو PDF أو SVG)", "Logo file (transparent PNG, PDF or SVG)"),
                        kind: .file, defaultValue: ""),
            OptionField(key: "pos", label: T("المكان", "Position"), kind: .choice([
                ("br", T("تحت يمين", "Bottom right")), ("bl", T("تحت يسار", "Bottom left")),
                ("tr", T("فوق يمين", "Top right")), ("tl", T("فوق يسار", "Top left")), ("c", T("بالنص", "Center"))]), defaultValue: "br"),
            OptionField(key: "size", label: T("حجمه من عرض الصورة", "Size (of image width)"), kind: .number(min: 3, max: 80, unit: "%"), defaultValue: "18"),
            OptionField(key: "margin", label: T("بعده عن الطرف", "Margin"), kind: .number(min: 0, max: 20, unit: "%"), defaultValue: "4"),
            OptionField(key: "opacity", label: T("الوضوح", "Opacity"), kind: .number(min: 10, max: 100, unit: "%"), defaultValue: "100"),
        ]
    ) { inputs, o in
        let logo = try loadLogo(o.string("logo"))
        var out: [URL] = []
        for url in inputs {
            let img = try ImageKit.load(url)
            let result = placeLogo(logo, on: img, pos: o.string("pos"), size: o.number("size", 18) / 100,
                                   margin: o.number("margin", 4) / 100, opacity: o.number("opacity", 100) / 100)
            let dest = Naming.output(for: url, ext: VisionTools.outputExt(url) == "png" ? "png" : "jpg", tag: "Logo")
            try ImageKit.write(result, to: dest, quality: 0.93, metadata: ImageKit.metadata(url))
            out.append(dest)
        }
        return ToolResult(files: out)
    }

    static func loadLogo(_ path: String) throws -> NSImage {
        let p = (path as NSString).expandingTildeInPath
        guard !p.isEmpty, let img = NSImage(contentsOf: URL(fileURLWithPath: p)), img.size.width > 0 else {
            throw DragError("اختار ملف اللوجو أول", "Choose the logo file first")
        }
        return img
    }

    static func placeLogo(_ logo: NSImage, on img: CGImage, pos: String, size: Double, margin: Double, opacity: Double) -> CGImage {
        let W = CGFloat(img.width), H = CGFloat(img.height)
        let lw = W * size, lh = lw * logo.size.height / logo.size.width
        let m = min(W, H) * margin
        let x: CGFloat = pos.hasSuffix("l") ? m : pos == "c" ? (W - lw) / 2 : W - lw - m
        let y: CGFloat = pos.hasPrefix("t") ? H - lh - m : pos == "c" ? (H - lh) / 2 : m
        var rect = NSRect(x: 0, y: 0, width: lw, height: lh)
        let cg = logo.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: 2))])
        return ImageKit.draw(width: img.width, height: img.height) { ctx in
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
            ctx.setAlpha(opacity)
            if let cg { ctx.draw(cg, in: CGRect(x: x, y: y, width: lw, height: lh)) }
        }
    }
}
