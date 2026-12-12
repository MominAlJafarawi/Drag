import AppKit
import ImageIO
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import PDFKit

enum ImageTools {
    static var all: [Tool] {
        convertTools + [compress, resize, frame, removeBackground, stripMetadata, toPDF]
    }

    // MARK: Convert wheel

    static let formats: [(ext: String, title: String, symbol: String, quality: Double)] = [
        ("jpg", "JPEG", "photo", 0.9), ("png", "PNG", "photo.on.rectangle", 1),
        ("webp", "WebP", "globe", 0.85), ("heic", "HEIC", "photo.stack", 0.85),
        ("avif", "AVIF", "sparkles", 0.8),
    ]

    static var convertTools: [Tool] {
        formats.map { f in
            let same: Set<String> = f.ext == "jpg" ? ["jpg", "jpeg"] : [f.ext]
            return Tool(id: "img.to.\(f.ext)", wheel: .convert, ar: f.title, en: f.title, symbol: f.symbol,
                        accepts: Accept.images(notExt: same)) { inputs, _ in
                var out: [URL] = []
                for url in inputs {
                    let img = try ImageKit.load(url)
                    let dest = Naming.output(for: url, ext: f.ext)
                    try ImageKit.write(img, to: dest, quality: f.quality, metadata: ImageKit.metadata(url))
                    out.append(dest)
                }
                return ToolResult(files: out)
            }
        } + [Tool(id: "img.to.pdf", wheel: .convert, ar: "PDF", en: "PDF", symbol: "doc.richtext",
                  accepts: Accept.all(.image)) { inputs, _ in
            try ToolResult(files: [makePDF(inputs, pageSize: "image")])
        }]
    }

    // MARK: Compress to a target size

    static let compress = Tool(
        id: "img.compress", wheel: .tools, ar: "ضغط", en: "Compress", symbol: "arrow.down.right.and.arrow.up.left",
        accepts: Accept.all(.image),
        fields: [
            OptionField(key: "kb", label: T("الحجم الأقصى", "Max size"), kind: .number(min: 20, max: 20000, unit: "KB"), defaultValue: "500"),
            OptionField(key: "format", label: T("الصيغة", "Format"), kind: .choice([
                ("same", T("نفس الصيغة", "Same")), ("jpg", "JPEG"), ("webp", "WebP"), ("heic", "HEIC")]), defaultValue: "same"),
        ]
    ) { inputs, o in
        var out: [URL] = [], notes: [String] = []
        for url in inputs {
            let (dest, bytes) = try compressImage(url, targetKB: Int(o.number("kb", 500)), format: o.string("format"))
            out.append(dest)
            notes.append("\(formatBytes(fileSize(url))) → \(formatBytes(bytes))")
        }
        return ToolResult(files: out, note: notes.count == 1 ? notes[0] : nil)
    }

    /// Lowers quality first, then size, until the file fits.
    static func compressImage(_ url: URL, targetKB: Int, format: String) throws -> (URL, Int) {
        let target = targetKB * 1024
        var img = try ImageKit.load(url)
        var ext = format == "same" ? url.pathExtension.lowercased() : format
        if ext == "jpeg" { ext = "jpg" }
        if !["jpg", "webp", "heic", "avif"].contains(ext) { ext = ImageKit.hasAlpha(img) ? "webp" : "jpg" }
        let meta = ImageKit.metadata(url)
        var best: Data?
        for _ in 0..<10 {
            if ext == "webp" {
                let d = try ImageKit.encodeWebP(img, quality: 0.8, targetBytes: target)
                if d.count <= target { best = d; break }
            } else {
                var lo = 0.2, hi = 0.92
                for _ in 0..<7 {
                    let q = (lo + hi) / 2
                    let d = try ImageKit.encode(img, ext: ext, quality: q, metadata: meta)
                    if d.count <= target { best = d; lo = q } else { hi = q }
                }
                if best != nil { break }
            }
            img = ImageKit.scaled(img, width: Int(Double(img.width) * 0.8), height: Int(Double(img.height) * 0.8))
            if img.width < 64 { break }
        }
        guard let data = best else {
            throw DragError("ما قدرت أوصل لهالحجم. جرّب حجم أكبر.", "Could not reach that size. Try a larger one.")
        }
        let dest = Naming.output(for: url, ext: ext, tag: "\(targetKB)KB")
        try data.write(to: dest, options: .atomic)
        return (dest, data.count)
    }

    // MARK: Resize

    static let resize = Tool(
        id: "img.resize", wheel: .tools, ar: "مقاس", en: "Resize", symbol: "arrow.up.left.and.arrow.down.right",
        accepts: Accept.all(.image),
        fields: [
            OptionField(key: "mode", label: T("حسب", "By"), kind: .choice([
                ("long", T("الضلع الأطول", "Longest side")), ("width", T("العرض", "Width")),
                ("percent", T("نسبة مئوية", "Percent"))]), defaultValue: "long"),
            OptionField(key: "value", label: T("القيمة", "Value"), kind: .number(min: 1, max: 20000, unit: "px / %"), defaultValue: "1920"),
        ]
    ) { inputs, o in
        var out: [URL] = []
        for url in inputs {
            let img = try ImageKit.load(url)
            let v = o.number("value", 1920)
            let factor: Double
            switch o.string("mode") {
            case "percent": factor = v / 100
            case "width": factor = v / Double(img.width)
            default: factor = v / Double(max(img.width, img.height))
            }
            guard factor > 0 else { throw DragError("قيمة غلط", "Invalid value") }
            let w = Int((Double(img.width) * factor).rounded()), h = Int((Double(img.height) * factor).rounded())
            let ext = ["jpg", "jpeg", "png", "heic", "avif", "tiff", "webp"].contains(url.pathExtension.lowercased())
                ? url.pathExtension.lowercased() : "png"
            let dest = Naming.output(for: url, ext: ext, tag: "\(w)x\(h)")
            try ImageKit.write(ImageKit.scaled(img, width: w, height: h), to: dest, quality: 0.9, metadata: ImageKit.metadata(url))
            out.append(dest)
        }
        return ToolResult(files: out)
    }

    // MARK: Social frame (Post / Story sizes)

    static let frameSizes: [(id: String, tag: String, w: Int, h: Int)] = [
        ("square", "Post-1x1", 1080, 1080), ("portrait", "Post-4x5", 1080, 1350),
        ("story", "Story", 1080, 1920), ("landscape", "16x9", 1920, 1080),
    ]

    static let frame = Tool(
        id: "img.frame", wheel: .tools, ar: "مقاسات سوشيال", en: "Social sizes", symbol: "rectangle.portrait.on.rectangle.portrait",
        accepts: Accept.all(.image),
        fields: [
            OptionField(key: "size", label: T("المقاس", "Size"), kind: .choice([
                ("all", T("Post و Story مع بعض", "Post + Story")), ("square", "Post 1:1 · 1080×1080"),
                ("portrait", "Post 4:5 · 1080×1350"), ("story", "Story/Reel · 1080×1920"),
                ("landscape", "16:9 · 1920×1080")]), defaultValue: "all"),
            OptionField(key: "fit", label: T("الصورة", "Image"), kind: .choice([
                ("fit", T("كاملة بدون قص", "Whole, no crop")), ("fill", T("تعبّي الإطار (قص)", "Fill (crop)"))]), defaultValue: "fit"),
            OptionField(key: "bg", label: T("الخلفية", "Background"), kind: .choice([
                ("blur", T("نفس الصورة مغبّشة", "Blurred image")), ("white", T("أبيض", "White")),
                ("black", T("أسود", "Black")), ("custom", T("لون (HEX)", "Color (HEX)"))]), defaultValue: "blur"),
            OptionField(key: "hex", label: "HEX", kind: .text(placeholder: "#F4EFE6"), defaultValue: "#F4EFE6"),
            OptionField(key: "pad", label: T("هامش", "Margin"), kind: .number(min: 0, max: 30, unit: "%"), defaultValue: "6"),
        ]
    ) { inputs, o in
        let sizes = o.string("size") == "all"
            ? frameSizes.filter { $0.id != "landscape" }
            : frameSizes.filter { $0.id == o.string("size") }
        var out: [URL] = []
        for url in inputs {
            let img = try ImageKit.load(url)
            for s in sizes {
                let framed = makeFrame(img, w: s.w, h: s.h, fill: o.string("fit") == "fill",
                                       bg: o.string("bg"), hex: o.string("hex"), pad: o.number("pad", 6) / 100)
                let dest = Naming.output(for: url, ext: "jpg", tag: s.tag)
                try ImageKit.write(framed, to: dest, quality: 0.92)
                out.append(dest)
            }
        }
        return ToolResult(files: out)
    }

    static func makeFrame(_ img: CGImage, w: Int, h: Int, fill: Bool, bg: String, hex: String, pad: Double) -> CGImage {
        let canvas = CGRect(x: 0, y: 0, width: w, height: h)
        let iw = Double(img.width), ih = Double(img.height)
        return ImageKit.draw(width: w, height: h) { ctx in
            if fill {
                let s = max(Double(w) / iw, Double(h) / ih)
                let r = CGRect(x: (Double(w) - iw * s) / 2, y: (Double(h) - ih * s) / 2, width: iw * s, height: ih * s)
                ctx.draw(img, in: r)
                return
            }
            switch bg {
            case "blur":
                let s = max(Double(w) / iw, Double(h) / ih) * 1.1
                let ci = CIImage(cgImage: img).transformed(by: CGAffineTransform(scaleX: s, y: s))
                let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: 40)
                    .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.06, kCIInputSaturationKey: 0.9])
                let off = CGRect(x: (iw * s - Double(w)) / 2, y: (ih * s - Double(h)) / 2, width: Double(w), height: Double(h))
                if let cg = ImageKit.cgImage(blurred, rect: off) { ctx.draw(cg, in: canvas) }
            case "black": ctx.setFillColor(.black); ctx.fill(canvas)
            case "custom": ctx.setFillColor(color(hex: hex)); ctx.fill(canvas)
            default: ctx.setFillColor(.white); ctx.fill(canvas)
            }
            let availW = Double(w) * (1 - 2 * pad), availH = Double(h) * (1 - 2 * pad)
            let s = min(availW / iw, availH / ih)
            let r = CGRect(x: (Double(w) - iw * s) / 2, y: (Double(h) - ih * s) / 2, width: iw * s, height: ih * s)
            ctx.draw(img, in: r)
        }
    }

    static func color(hex: String) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return .white }
        return CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    // MARK: Remove background (Vision, on device)

    static let removeBackground = Tool(
        id: "img.removebg", wheel: .tools, ar: "شيل الخلفية", en: "Remove BG", symbol: "person.crop.rectangle.badge.plus",
        accepts: Accept.all(.image),
        fields: [OptionField(key: "crop", label: T("قص على الشي", "Crop to subject"), kind: .toggle, defaultValue: "0")]
    ) { inputs, o in
        var out: [URL] = []
        for url in inputs {
            let cut = try cutout(try ImageKit.load(url), crop: o.flag("crop"))
            let dest = Naming.output(for: url, ext: "png", tag: "ohne-BG")
            try ImageKit.write(cut, to: dest)
            out.append(dest)
        }
        return ToolResult(files: out)
    }

    static func cutout(_ img: CGImage, crop: Bool) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: img)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw DragError("ما لقيت شي واضح بالصورة لأفصله عن الخلفية", "No clear subject found")
        }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler,
                                                    croppedToInstancesExtent: crop)
        guard let cg = ImageKit.cgImage(CIImage(cvPixelBuffer: buffer)) else {
            throw DragError("فشل فصل الخلفية", "Background removal failed")
        }
        return cg
    }

    // MARK: Strip metadata (EXIF, GPS)

    static let stripMetadata = Tool(
        id: "img.strip", wheel: .tools, ar: "امسح بيانات الصورة", en: "Strip metadata", symbol: "location.slash",
        accepts: Accept.all(.image)
    ) { inputs, _ in
        var out: [URL] = []
        for url in inputs {
            let dest = Naming.output(for: url, ext: url.pathExtension.lowercased(), tag: "clean")
            try strip(url, to: dest)
            out.append(dest)
        }
        return ToolResult(files: out, note: T("انمسح الموقع ومعلومات الكاميرا", "Location and camera data removed"))
    }

    /// Lossless where ImageIO allows it; otherwise the pixels are re-encoded without metadata.
    static func strip(_ url: URL, to dest: URL) throws {
        let ext = url.pathExtension.lowercased()
        let data = NSMutableData()
        if ["jpg", "jpeg", "png", "heic", "tiff", "tif"].contains(ext),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let type = CGImageSourceGetType(src),
           let d = CGImageDestinationCreateWithData(data, type, 1, nil) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
            let opts: [CFString: Any] = [
                kCGImageDestinationMetadata: CGImageMetadataCreateMutable(),
                kCGImageDestinationMergeMetadata: false,
                kCGImageMetadataShouldExcludeXMP: true,
                kCGImageMetadataShouldExcludeGPS: true,
                kCGImageDestinationOrientation: orientation,
            ]
            var err: Unmanaged<CFError>?
            if CGImageDestinationCopyImageSource(d, src, opts as CFDictionary, &err) {
                try (data as Data).write(to: dest, options: .atomic)
                if !hasPrivateData(dest) { return }
                try? FileManager.default.removeItem(at: dest)
            }
        }
        try ImageKit.write(try ImageKit.load(url), to: dest, quality: 0.95)
    }

    /// True when GPS, camera or date data is still in the file.
    static func hasPrivateData(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        if p[kCGImagePropertyGPSDictionary] != nil { return true }
        if let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any],
           exif[kCGImagePropertyExifDateTimeOriginal] != nil || exif[kCGImagePropertyExifLensModel] != nil { return true }
        if let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           tiff[kCGImagePropertyTIFFModel] != nil || tiff[kCGImagePropertyTIFFMake] != nil { return true }
        return false
    }

    // MARK: Images to one PDF

    static let toPDF = Tool(
        id: "img.pdf", wheel: .tools, ar: "صور ← PDF", en: "Images → PDF", symbol: "doc.on.doc",
        accepts: Accept.all(.image),
        fields: [OptionField(key: "page", label: T("الصفحة", "Page"), kind: .choice([
            ("a4", "A4"), ("image", T("قد الصورة", "Image size"))]), defaultValue: "a4")]
    ) { inputs, o in
        try ToolResult(files: [makePDF(inputs, pageSize: o.string("page"))])
    }

    static func makePDF(_ inputs: [URL], pageSize: String) throws -> URL {
        let sorted = inputs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let doc = PDFDocument()
        for (i, url) in sorted.enumerated() {
            let img = try ImageKit.load(url)
            let ns = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
            if pageSize == "a4" {
                let a4 = CGSize(width: 595, height: 842), margin = 24.0
                let s = min((a4.width - 2 * margin) / Double(img.width), (a4.height - 2 * margin) / Double(img.height))
                let page = NSImage(size: a4)
                page.lockFocus()
                NSColor.white.setFill(); NSRect(origin: .zero, size: a4).fill()
                let w = Double(img.width) * s, h = Double(img.height) * s
                ns.draw(in: NSRect(x: (a4.width - w) / 2, y: (a4.height - h) / 2, width: w, height: h))
                page.unlockFocus()
                if let p = PDFPage(image: page) { doc.insert(p, at: i) }
            } else if let p = PDFPage(image: ns) {
                doc.insert(p, at: i)
            }
        }
        let dest = Naming.output(for: sorted[0], ext: "pdf", tag: sorted.count > 1 ? "\(sorted.count)-Bilder" : nil)
        guard doc.write(to: dest) else { throw DragError("فشل حفظ PDF", "Saving PDF failed") }
        return dest
    }
}
