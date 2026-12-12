import AppKit
import NaturalLanguage

/// Documents, office files and e-books: to PDF, between formats, and EPUB.
enum OfficeTools {
    static var all: [Tool] { [toPDF, docConvert, officeConvert] }

    static func isAppleOrOffice(_ url: URL) -> Bool {
        ["pages", "key", "numbers", "pptx", "ppt", "odp", "xlsx", "xls", "ods"].contains(url.pathExtension.lowercased())
    }
    static func isWordFile(_ url: URL) -> Bool { ["docx", "doc", "odt"].contains(url.pathExtension.lowercased()) }

    // MARK: Anything → PDF

    static let toPDF = Tool(
        id: "office.pdf", wheel: .convert, ar: "PDF", en: "PDF", symbol: "doc.richtext",
        accepts: Accept.allIn([.document, .presentation, .spreadsheet, .ebook]),
        fields: [OptionField(key: "word", label: T("ملفات Word: افتحها بـ Pages (أدق للتنسيق)", "Word files: use Pages (keeps layout better)"),
                             kind: .toggle, defaultValue: "1")]
    ) { inputs, o in
        var out: [URL] = []
        for src in inputs {
            let dest = Naming.output(for: src, ext: "pdf")
            switch FileKind.of(src) {
            case .presentation: try AppExport.run(src, app: "Keynote", as: "PDF", to: dest)
            case .spreadsheet:
                if src.pathExtension.lowercased() == "csv" { try TextKit.pdf(try TextKit.load(src), to: dest) }
                else { try AppExport.run(src, app: "Numbers", as: "PDF", to: dest) }
            case .ebook: try TextKit.pdf(try EPUB.read(src), to: dest)
            default:
                if src.pathExtension.lowercased() == "pages" || (isWordFile(src) && o.flag("word") && AppExport.installed("Pages")) {
                    try AppExport.run(src, app: "Pages", as: "PDF", to: dest)
                } else {
                    try TextKit.pdf(try TextKit.load(src), to: dest)
                }
            }
            out.append(dest)
        }
        return ToolResult(files: out)
    }

    // MARK: Text documents and e-books → another text format

    static let docConvert = Tool(
        id: "doc.convert", wheel: .convert, ar: "حوّل المستند", en: "Convert document", symbol: "doc.text",
        accepts: { k, u in
            !k.isEmpty && zip(k, u).allSatisfy { ($0 == .document && $1.pathExtension.lowercased() != "pages") || $0 == .ebook }
        },
        fields: [OptionField(key: "to", label: T("لـ", "To"), kind: .choice([
            ("docx", "Word (docx)"), ("epub", "EPUB " + T("(كتاب)", "(e-book)")), ("txt", T("نص عادي (txt)", "Plain text (txt)")),
            ("rtf", "RTF"), ("html", "HTML"), ("odt", "ODT")]), defaultValue: "docx")]
    ) { inputs, o in
        let to = o.string("to")
        var out: [URL] = []
        for src in inputs {
            guard src.pathExtension.lowercased() != to else { continue }
            let text = FileKind.of(src) == .ebook ? try EPUB.read(src) : try TextKit.load(src)
            let dest = Naming.output(for: src, ext: to)
            if to == "epub" { try EPUB.write(text, title: src.deletingPathExtension().lastPathComponent, to: dest) }
            else { try TextKit.save(text, as: to, to: dest) }
            out.append(dest)
        }
        guard !out.isEmpty else { throw DragError("الملفات أصلاً بهالصيغة", "The files are already in that format") }
        return ToolResult(files: out)
    }

    // MARK: Apple ↔ Microsoft office files (through Keynote, Numbers, Pages)

    static let officeConvert = Tool(
        id: "office.convert", wheel: .convert, ar: "أوفيس ↔ آبل", en: "Office ↔ Apple", symbol: "arrow.left.arrow.right.square",
        accepts: { k, u in
            !k.isEmpty && zip(k, u).allSatisfy { kind, url in
                kind == .presentation || (kind == .spreadsheet && url.pathExtension.lowercased() != "csv")
                    || ["pages", "docx", "doc", "odt"].contains(url.pathExtension.lowercased())
            }
        },
        fields: [OptionField(key: "to", label: T("لـ", "To"), kind: .choice([
            ("office", "PowerPoint / Excel / Word"), ("apple", "Keynote / Numbers / Pages"),
            ("csv", T("CSV (جداول بس)", "CSV (spreadsheets only)")), ("images", T("صور للشرائح (عروض بس)", "Slide images (presentations only)"))]),
            defaultValue: "office")]
    ) { inputs, o in
        var out: [URL] = []
        for src in inputs {
            let kind = FileKind.of(src)
            let app = kind == .presentation ? "Keynote" : kind == .spreadsheet ? "Numbers" : "Pages"
            switch o.string("to") {
            case "office":
                let ext = app == "Keynote" ? "pptx" : app == "Numbers" ? "xlsx" : "docx"
                let format = app == "Keynote" ? "Microsoft PowerPoint" : app == "Numbers" ? "Microsoft Excel" : "Microsoft Word"
                let dest = Naming.output(for: src, ext: ext)
                try AppExport.run(src, app: app, as: format, to: dest)
                out.append(dest)
            case "apple":
                let ext = app == "Keynote" ? "key" : app == "Numbers" ? "numbers" : "pages"
                let dest = Naming.output(for: src, ext: ext)
                try AppExport.run(src, app: app, as: nil, to: dest)
                out.append(dest)
            case "csv":
                guard kind == .spreadsheet else { throw DragError("CSV للجداول بس", "CSV is for spreadsheets only") }
                let dest = Naming.output(for: src, ext: "csv")
                try AppExport.run(src, app: app, as: "CSV", to: dest)
                out.append(dest)
            default:
                guard kind == .presentation else { throw DragError("صور الشرائح للعروض بس", "Slide images are for presentations only") }
                let folder = Naming.folderForMany(source: src, tag: "Folien")
                try? FileManager.default.removeItem(at: folder)
                try AppExport.run(src, app: app, as: "slide images", to: folder, extra: "with properties {image format:PNG}")
                out.append(folder)
            }
        }
        return ToolResult(files: out)
    }
}

/// Runs Keynote, Numbers or Pages through AppleScript to open a file and export or save it.
enum AppExport {
    static func installed(_ app: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iWork.\(app)") != nil
    }

    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

    /// `format` nil means save in the app's own format.
    static func run(_ src: URL, app: String, as format: String?, to dest: URL, extra: String = "") throws {
        guard installed(app) else { throw DragError("\(app) مش مركّب. نزّله من App Store.", "\(app) is not installed (App Store).") }
        let action = format.map { "export d to (POSIX file \"\(esc(dest.path))\") as \($0) \(extra)" }
            ?? "save d in (POSIX file \"\(esc(dest.path))\")"
        let script = """
        with timeout of 600 seconds
            tell application "\(app)"
                set d to open (POSIX file "\(esc(src.path))")
                \(action)
                close d saving no
            end tell
        end timeout
        """
        do { try Shell.run("osascript", ["-e", script]) } catch {
            let msg = error.localizedDescription
            if msg.contains("-1743") || msg.lowercased().contains("not authorized") {
                throw DragError("اسمح لـ Drag يتحكم بـ \(app): إعدادات النظام ← الخصوصية والأمان ← الأتمتة",
                                "Allow Drag to control \(app): System Settings → Privacy & Security → Automation")
            }
            throw error
        }
        guard FileManager.default.fileExists(atPath: dest.path) else { throw DragError("\(app) ما طلّع الملف", "\(app) did not write the file") }
    }
}

/// Reading text documents, laying them out on A4 pages, and saving them in other formats.
enum TextKit {
    static let baseFont = NSFont.systemFont(ofSize: 12)

    static func paragraph() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.baseWritingDirection = .natural
        p.paragraphSpacing = 6
        p.lineHeightMultiple = 1.15
        return p
    }

    static func readString(_ url: URL) throws -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        var enc = String.Encoding.utf8
        return try String(contentsOf: url, usedEncoding: &enc)
    }

    static func load(_ url: URL) throws -> NSAttributedString {
        switch url.pathExtension.lowercased() {
        case "md", "markdown": return directed(markdown(try readString(url)))
        case "txt", "srt", "csv":
            return directed(NSAttributedString(string: try readString(url), attributes: [.font: baseFont, .paragraphStyle: paragraph()]))
        default:
            var result: NSAttributedString?
            var failure: Error?
            onMain {
                do { result = try NSAttributedString(url: url, options: [:], documentAttributes: nil) } catch { failure = error }
            }
            guard let result else {
                throw DragError("ما قدرت أقرأ المستند: \(failure?.localizedDescription ?? "")", "Cannot read the document: \(failure?.localizedDescription ?? "")")
            }
            return result
        }
    }

    /// Paragraphs that start with Arabic (or Hebrew/Persian) letters run right to left and align right.
    static func directed(_ text: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        let ns = out.string as NSString
        var loc = 0
        while loc < ns.length {
            let range = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            loc = NSMaxRange(range)
            let line = ns.substring(with: range)
            guard let first = line.unicodeScalars.first(where: { CharacterSet.letters.contains($0) }),
                  (0x0590...0x08FF).contains(first.value) || (0xFB1D...0xFEFF).contains(first.value) else { continue }
            let style = (out.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle ?? paragraph())
                .mutableCopy() as! NSMutableParagraphStyle
            style.baseWritingDirection = .rightToLeft
            style.alignment = .right
            out.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return out
    }

    /// Simple Markdown: headings, bullets, bold markers removed.
    static func markdown(_ s: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for raw in s.components(separatedBy: "\n") {
            var line = raw.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            var font = baseFont
            if let r = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                let level = line[r].filter { $0 == "#" }.count
                font = NSFont.boldSystemFont(ofSize: [22, 18, 15, 13, 12, 12][level - 1])
                line.removeSubrange(r)
            } else if let r = line.range(of: #"^\s*[-*+]\s+"#, options: .regularExpression) {
                line.replaceSubrange(r, with: "• ")
            }
            out.append(NSAttributedString(string: line + "\n", attributes: [.font: font, .paragraphStyle: paragraph()]))
        }
        return out
    }

    static func save(_ text: NSAttributedString, as ext: String, to url: URL) throws {
        if ext == "txt" { try text.string.write(to: url, atomically: true, encoding: .utf8); return }
        let type: NSAttributedString.DocumentType = ext == "docx" ? .officeOpenXML : ext == "rtf" ? .rtf : ext == "html" ? .html : .openDocument
        var data: Data?
        var failure: Error?
        onMain {
            do { data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: type]) }
            catch { failure = error }
        }
        guard let data else { throw failure ?? DragError("فشل الحفظ", "Saving failed") }
        try data.write(to: url, options: .atomic)
    }

    /// Lays the text out on A4 pages with 2 cm margins.
    static func pdf(_ text: NSAttributedString, to url: URL) throws {
        var failure: Error?
        onMain {
            var box = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
            let margin: CGFloat = 56
            let size = CGSize(width: box.width - 2 * margin, height: box.height - 2 * margin)
            let storage = NSTextStorage(attributedString: text)
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            var containers: [NSTextContainer] = []
            while containers.count < 5000 {
                let c = NSTextContainer(size: size)
                c.lineFragmentPadding = 0
                layout.addTextContainer(c)
                containers.append(c)
                let r = layout.glyphRange(for: c)
                if NSMaxRange(r) >= layout.numberOfGlyphs || (r.length == 0 && containers.count > 1) { break }
            }
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
                failure = DragError("ما قدرت أعمل الـ PDF", "Cannot create the PDF"); return
            }
            for c in containers {
                let r = layout.glyphRange(for: c)
                if r.length == 0 && containers.count > 1 { continue }
                ctx.beginPDFPage(nil)
                ctx.saveGState()
                ctx.translateBy(x: 0, y: box.height)
                ctx.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                layout.drawBackground(forGlyphRange: r, at: CGPoint(x: margin, y: margin))
                layout.drawGlyphs(forGlyphRange: r, at: CGPoint(x: margin, y: margin))
                NSGraphicsContext.restoreGraphicsState()
                ctx.restoreGState()
                ctx.endPDFPage()
            }
            ctx.closePDF()
        }
        if let failure { throw failure }
    }
}

/// Minimal EPUB 3 reading and writing.
enum EPUB {
    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func language(_ s: String) -> String {
        let r = NLLanguageRecognizer()
        r.processString(String(s.prefix(4000)))
        return r.dominantLanguage?.rawValue ?? "en"
    }

    static func write(_ text: NSAttributedString, title: String, to dest: URL) throws {
        let root = Temp.dir.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("OEBPS"), withIntermediateDirectories: true)
        let lang = language(text.string)
        let dir = lang == "ar" || lang == "he" || lang == "fa" || lang == "ur" ? "rtl" : "ltr"

        // Paragraphs; larger or bold short lines become headings.
        var body = ""
        let ns = text.string as NSString
        var loc = 0
        while loc < ns.length {
            let range = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            loc = NSMaxRange(range)
            let line = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
            let big = (font?.pointSize ?? 12) >= 15
            let bold = font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false
            body += (big || (bold && line.count < 80)) ? "<h2>\(xml(line))</h2>\n" : "<p dir=\"auto\">\(xml(line))</p>\n"
        }
        let id = "urn:uuid:\(UUID().uuidString)"
        let stamp = ISO8601DateFormatter().string(from: Date()).prefix(19) + "Z"
        let files: [(String, String)] = [
            ("mimetype", "application/epub+zip"),
            ("META-INF/container.xml", """
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
              <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """),
            ("OEBPS/content.opf", """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" dir="\(dir)">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:identifier id="bookid">\(id)</dc:identifier>
                <dc:title>\(xml(title))</dc:title>
                <dc:language>\(lang)</dc:language>
                <meta property="dcterms:modified">\(stamp)</meta>
              </metadata>
              <manifest>
                <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
                <item id="text" href="text.xhtml" media-type="application/xhtml+xml"/>
              </manifest>
              <spine page-progression-direction="\(dir)"><itemref idref="text"/></spine>
            </package>
            """),
            ("OEBPS/nav.xhtml", """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(lang)" dir="\(dir)">
            <head><title>\(xml(title))</title></head>
            <body><nav epub:type="toc"><ol><li><a href="text.xhtml">\(xml(title))</a></li></ol></nav></body>
            </html>
            """),
            ("OEBPS/text.xhtml", """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" lang="\(lang)" dir="\(dir)">
            <head><title>\(xml(title))</title><style>body{line-height:1.5} h2{margin-top:1.4em}</style></head>
            <body>
            <h1>\(xml(title))</h1>
            \(body)</body>
            </html>
            """),
        ]
        for (path, content) in files {
            try content.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        let tmp = Temp.file("epub")
        defer { try? fm.removeItem(at: tmp) }
        try Shell.run("zip", ["-X0q", tmp.path, "mimetype"], in: root)
        try Shell.run("zip", ["-Xr9Dq", tmp.path, "META-INF", "OEBPS"], in: root)
        try fm.moveItem(at: tmp, to: dest)
    }

    static func attributes(_ tag: String) -> [String: String] {
        var out: [String: String] = [:]
        let re = try! NSRegularExpression(pattern: #"([\w:-]+)\s*=\s*["']([^"']*)["']"#)
        for m in re.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            if let k = Range(m.range(at: 1), in: tag), let v = Range(m.range(at: 2), in: tag) { out[String(tag[k])] = String(tag[v]) }
        }
        return out
    }

    static func tags(_ name: String, in s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: "<\(name)\\b[^>]*>", options: .caseInsensitive)
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
    }

    /// Reads the book's chapters in reading order.
    static func read(_ url: URL) throws -> NSAttributedString {
        let dir = Temp.dir.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Shell.run("tar", ["-xf", url.path, "-C", dir.path])
        let container = try String(contentsOf: dir.appendingPathComponent("META-INF/container.xml"), encoding: .utf8)
        guard let opfPath = tags("rootfile", in: container).compactMap({ attributes($0)["full-path"] }).first else {
            throw DragError("ملف EPUB مش سليم", "Invalid EPUB")
        }
        let opfURL = dir.appendingPathComponent(opfPath)
        let opf = try String(contentsOf: opfURL, encoding: .utf8)
        var manifest: [String: String] = [:]
        for t in tags("item", in: opf) {
            let a = attributes(t)
            if let id = a["id"], let href = a["href"] { manifest[id] = href }
        }
        let spine = tags("itemref", in: opf).compactMap { attributes($0)["idref"] }
        let out = NSMutableAttributedString()
        let base = opfURL.deletingLastPathComponent().standardizedFileURL
        for id in spine {
            guard let href = manifest[id]?.removingPercentEncoding else { continue }
            let file = base.appendingPathComponent(href).standardizedFileURL
            guard file.path.hasPrefix(dir.standardizedFileURL.path), let data = try? Data(contentsOf: file) else { continue }
            var part: NSAttributedString?
            onMain {
                part = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                                      .characterEncoding: String.Encoding.utf8.rawValue],
                                               documentAttributes: nil)
            }
            if let part { out.append(part); out.append(NSAttributedString(string: "\n")) }
        }
        guard out.length > 0 else { throw DragError("ما لقيت نص بالكتاب", "No text found in the book") }
        return out
    }
}
