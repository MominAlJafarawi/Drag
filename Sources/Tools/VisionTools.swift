import AppKit
import Vision
import PDFKit
import CoreImage

/// Text, QR codes and faces, all on device with Apple Vision.
enum VisionTools {
    static var all: [Tool] { [ocr, readQR, blurFaces] }

    static let imageOrPDF = Accept.allIn([.image, .pdf])

    // MARK: Text from image or PDF

    static let ocr = Tool(
        id: "vis.ocr", wheel: .tools, ar: "طلّع النص", en: "Extract text", symbol: "text.viewfinder",
        accepts: imageOrPDF,
        fields: [
            OptionField(key: "lang", label: T("لغة النص", "Text language"), kind: .choice([
                ("auto", T("تلقائي", "Automatic")), ("ar", "العربية"), ("de", "Deutsch"), ("en", "English")]), defaultValue: "auto"),
            OptionField(key: "save", label: T("احفظ ملف نص كمان (غير النسخ)", "Also save a text file"), kind: .toggle, defaultValue: "1"),
        ]
    ) { inputs, o in
        var all: [String] = [], files: [URL] = []
        for url in inputs {
            let text = try extractText(url, lang: o.string("lang"))
            all.append(text)
            if o.flag("save") {
                let dest = Naming.output(for: url, ext: "txt", tag: "Text")
                try text.write(to: dest, atomically: true, encoding: .utf8)
                files.append(dest)
            }
        }
        let joined = all.joined(separator: "\n\n")
        guard !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DragError("ما لقيت نص بالملف", "No text found")
        }
        onMain {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
        }
        let words = joined.split { $0.isWhitespace }.count
        return ToolResult(files: files, note: T("انتسخ النص (\(words) كلمة)", "Text copied (\(words) words)"))
    }

    static func extractText(_ url: URL, lang: String) throws -> String {
        if FileKind.of(url) == .pdf {
            let doc = try PDFTools.open(url)
            var pages: [String] = []
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                // Use the PDF's own text when it has it; scan the page otherwise.
                let own = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                pages.append(own.count > 20 ? own : try recognize(PDFTools.render(page, dpi: 300), lang: lang))
            }
            return pages.joined(separator: "\n\n")
        }
        return try recognize(ImageKit.load(url), lang: lang)
    }

    static func recognize(_ img: CGImage, lang: String) throws -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        switch lang {
        case "ar": req.recognitionLanguages = ["ar-SA", "en-US"]
        case "de": req.recognitionLanguages = ["de-DE", "en-US"]
        case "en": req.recognitionLanguages = ["en-US"]
        default:
            req.automaticallyDetectsLanguage = true
            req.recognitionLanguages = ["ar-SA", "de-DE", "en-US"]
        }
        try VNImageRequestHandler(cgImage: img).perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    // MARK: QR codes

    static let readQR = Tool(
        id: "vis.qr", wheel: .tools, ar: "اقرأ QR", en: "Read QR", symbol: "qrcode.viewfinder",
        accepts: imageOrPDF
    ) { inputs, _ in
        var codes: [String] = []
        for url in inputs {
            let images: [CGImage]
            if FileKind.of(url) == .pdf {
                let doc = try PDFTools.open(url)
                images = (0..<min(doc.pageCount, 20)).compactMap { doc.page(at: $0) }.map { PDFTools.render($0, dpi: 200) }
            } else {
                images = [try ImageKit.load(url)]
            }
            for img in images { codes += try barcodes(img) }
        }
        guard !codes.isEmpty else { throw DragError("ما لقيت QR بالملف", "No QR codes found") }
        let text = codes.joined(separator: "\n")
        onMain {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        return ToolResult(note: T("انتسخ: ", "Copied: ") + String(text.prefix(120)))
    }

    static func barcodes(_ img: CGImage) throws -> [String] {
        let req = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: img).perform([req])
        var seen = Set<String>()
        return (req.results ?? []).compactMap(\.payloadStringValue).filter { seen.insert($0).inserted }
    }

    // MARK: Hide faces automatically

    static let blurFaces = Tool(
        id: "vis.faces", wheel: .tools, ar: "خبّي الوجوه", en: "Hide faces", symbol: "face.dashed",
        accepts: Accept.all(.image),
        fields: [OptionField(key: "style", label: T("الطريقة", "Style"), kind: .choice([
            ("pixel", T("مربعات (Pixel)", "Pixelate")), ("blur", T("تغبيش", "Blur")), ("black", T("أسود", "Black box"))]),
            defaultValue: "pixel")]
    ) { inputs, o in
        var out: [URL] = [], total = 0
        for url in inputs {
            let img = try ImageKit.load(url)
            let faces = try faceRects(img)
            total += faces.count
            guard !faces.isEmpty else { continue }
            let dest = Naming.output(for: url, ext: outputExt(url), tag: "anonym")
            try ImageKit.write(Redactor.apply(img, rects: faces, style: o.string("style")), to: dest, quality: 0.92)
            out.append(dest)
        }
        guard total > 0 else { throw DragError("ما لقيت وجوه بالصورة", "No faces found") }
        return ToolResult(files: out, note: T("\(total) وجه انخبّى", "\(total) face(s) hidden"))
    }

    /// Face boxes in image pixels (origin bottom-left), slightly enlarged to cover hair and chin.
    static func faceRects(_ img: CGImage) throws -> [CGRect] {
        let req = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: img).perform([req])
        let W = CGFloat(img.width), H = CGFloat(img.height)
        return (req.results ?? []).map {
            let b = $0.boundingBox
            return CGRect(x: b.minX * W, y: b.minY * H, width: b.width * W, height: b.height * H).insetBy(dx: -b.width * W * 0.18, dy: -b.height * H * 0.25)
        }
    }

    /// Text boxes in image pixels, used by the redaction editor.
    static func textRects(_ img: CGImage) throws -> [CGRect] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        try VNImageRequestHandler(cgImage: img).perform([req])
        let W = CGFloat(img.width), H = CGFloat(img.height)
        return (req.results ?? []).map {
            let b = $0.boundingBox
            return CGRect(x: b.minX * W, y: b.minY * H, width: b.width * W, height: b.height * H).insetBy(dx: -4, dy: -4)
        }
    }

    static func outputExt(_ url: URL) -> String {
        let e = url.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "heic", "webp"].contains(e) ? e : "jpg"
    }
}

/// Covers parts of an image: pixelate, blur or a solid box. Rects are in pixels, origin bottom-left.
enum Redactor {
    static func apply(_ img: CGImage, rects: [CGRect], style: String) -> CGImage {
        let full = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        let base = CIImage(cgImage: img)
        var covered = base
        switch style {
        case "black": break
        case "blur":
            let blur = base.clampedToExtent().applyingGaussianBlur(sigma: max(full.width, full.height) / 60).cropped(to: full)
            covered = blur
        default:
            let scale = max(12, max(full.width, full.height) / 45)
            covered = base.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: scale]).cropped(to: full)
        }
        let coveredCG = ImageKit.cgImage(covered) ?? img
        return ImageKit.draw(width: img.width, height: img.height) { ctx in
            ctx.draw(img, in: full)
            for r in rects {
                let clip = r.intersection(full)
                guard !clip.isNull else { continue }
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: clip, cornerWidth: min(clip.width, clip.height) * 0.08,
                                   cornerHeight: min(clip.width, clip.height) * 0.08, transform: nil))
                ctx.clip()
                if style == "black" {
                    ctx.setFillColor(.black); ctx.fill(clip)
                } else {
                    ctx.draw(coveredCG, in: full)
                }
                ctx.restoreGState()
            }
        }
    }
}
