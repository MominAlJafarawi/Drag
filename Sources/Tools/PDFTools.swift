import AppKit
import PDFKit
import Quartz

enum PDFTools {
    static var all: [Tool] { [toPNG, toJPG, merge, compress] }

    static func open(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else {
            throw DragError("ما قدرت أفتح \(url.lastPathComponent)", "Cannot open \(url.lastPathComponent)")
        }
        if doc.isLocked { throw DragError("الملف \(url.lastPathComponent) مقفول بكلمة سر", "\(url.lastPathComponent) is password protected") }
        return doc
    }

    // MARK: Convert wheel: pages to images

    static let toPNG = Tool(id: "pdf.to.png", wheel: .convert, ar: "صور PNG", en: "PNG pages", symbol: "photo.on.rectangle",
                            accepts: Accept.all(.pdf)) { inputs, _ in try pagesToImages(inputs, ext: "png") }
    static let toJPG = Tool(id: "pdf.to.jpg", wheel: .convert, ar: "صور JPEG", en: "JPEG pages", symbol: "photo",
                            accepts: Accept.all(.pdf)) { inputs, _ in try pagesToImages(inputs, ext: "jpg") }

    static func pagesToImages(_ inputs: [URL], ext: String, dpi: Double = 200) throws -> ToolResult {
        var out: [URL] = []
        for url in inputs {
            let doc = try open(url)
            let many = doc.pageCount >= 5
            let folder = many ? Naming.folderForMany(source: url, tag: "Seiten") : nil
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                let img = render(page, dpi: dpi)
                let dest = Naming.output(for: url, ext: ext, part: doc.pageCount > 1 ? i + 1 : nil, in: folder)
                try ImageKit.write(img, to: dest, quality: 0.9)
                out.append(dest)
            }
        }
        return ToolResult(files: out)
    }

    static func render(_ page: PDFPage, dpi: Double) -> CGImage {
        let box = page.bounds(for: .mediaBox)
        let rotated = page.rotation % 180 != 0
        let wPt = rotated ? box.height : box.width, hPt = rotated ? box.width : box.height
        let s = dpi / 72
        return ImageKit.draw(width: Int(wPt * s), height: Int(hPt * s)) { ctx in
            ctx.setFillColor(.white)
            ctx.fill(CGRect(x: 0, y: 0, width: wPt * s, height: hPt * s))
            ctx.scaleBy(x: s, y: s)
            page.draw(with: .mediaBox, to: ctx)
        }
    }

    // MARK: Tools wheel

    static let merge = Tool(id: "pdf.merge", wheel: .tools, ar: "دمج PDF", en: "Merge PDFs", symbol: "rectangle.stack.badge.plus",
                            accepts: { k, _ in k.count >= 2 && k.allSatisfy { $0 == .pdf || $0 == .image } && k.contains(.pdf) }) { inputs, _ in
        let sorted = inputs.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let doc = PDFDocument()
        for url in sorted {
            if FileKind.of(url) == .image {
                let img = try ImageKit.load(url)
                if let p = PDFPage(image: NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))) {
                    doc.insert(p, at: doc.pageCount)
                }
                continue
            }
            let part = try open(url)
            for i in 0..<part.pageCount { if let p = part.page(at: i) { doc.insert(p, at: doc.pageCount) } }
        }
        let dest = Naming.output(for: sorted[0], ext: "pdf", tag: "zusammen")
        guard doc.write(to: dest) else { throw DragError("فشل حفظ PDF", "Saving PDF failed") }
        return ToolResult(files: [dest], note: T("\(doc.pageCount) صفحة", "\(doc.pageCount) pages"))
    }

    static let compress = Tool(id: "pdf.compress", wheel: .tools, ar: "ضغط PDF", en: "Compress PDF",
                               symbol: "arrow.down.right.and.arrow.up.left", accepts: Accept.all(.pdf),
                               fields: [OptionField(key: "level", label: T("المستوى", "Level"), kind: .choice([
                                   ("light", T("خفيف (للطباعة)", "Light (print)")),
                                   ("medium", T("متوسط (للإيميل، مقترح)", "Medium (email, suggested)")),
                                   ("strong", T("قوي (أصغر حجم)", "Strong (smallest)"))]), defaultValue: "medium")]) { inputs, o in
        var files: [URL] = [], notes: [String] = []
        for url in inputs {
            let doc = try open(url)
            let tmp = Temp.file("pdf")
            let ok = doc.write(to: tmp, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter(o.string("level"))])
            let before = fileSize(url), after = fileSize(tmp)
            guard ok, after > 0, after < Int(Double(before) * 0.97) else {
                try? FileManager.default.removeItem(at: tmp)
                notes.append(T("\(url.lastPathComponent) مضغوط أصلاً", "\(url.lastPathComponent) is already small"))
                continue
            }
            let dest = Naming.output(for: url, ext: "pdf", tag: "klein")
            try FileManager.default.moveItem(at: tmp, to: dest)
            files.append(dest)
            notes.append("\(formatBytes(before)) → \(formatBytes(after))")
        }
        return ToolResult(files: files, note: notes.joined(separator: "\n"))
    }

    /// Image downsampling + JPEG quality, the same mechanism as Preview's "Reduce File Size".
    static func filter(_ level: String) -> QuartzFilter {
        let (q, dpi, maxSide): (Double, Int, Int) = switch level {
        case "light": (0.82, 220, 3400)
        case "strong": (0.55, 110, 1600)
        default: (0.7, 150, 2400)
        }
        let settings: [String: Any] = [
            "Compression Quality": q, "ImageCompression": "ImageJPEGCompress",
            "ImageScaleSettings": ["ImageResolution": dpi, "ImageScaleInterpolate": true, "ImageSizeMax": maxSide, "ImageSizeMin": 0],
        ]
        return QuartzFilter(properties: ["Domains": ["Applications": true], "FilterType": 1, "Name": "Drag",
                                         "FilterData": ["ColorSettings": ["ImageSettings": settings]]])
    }
}
