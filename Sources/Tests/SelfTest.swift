import AppKit
import ImageIO
import PDFKit
import CryptoKit

/// `Drag --selftest <dir>`: makes test files, runs every tool on them, checks the results.
enum SelfTest {
    struct Case { let name: String; let body: () throws -> String? }   // nil = pass, text = failure
    static var dir = URL(fileURLWithPath: "/tmp")
    static var cases: [Case] = []

    static func run(in folder: URL) -> Bool {
        setenv("DRAG_DATA", folder.appendingPathComponent("data").path, 1)
        Settings.shared.useTestStore()
        Settings.shared.language = "en"
        Temp.clean()
        dir = folder
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let fixtures: [URL]
        do { fixtures = try makeFixtures() } catch { print("FAIL fixtures: \(error)"); return false }
        let hashes = Dictionary(uniqueKeysWithValues: fixtures.map { ($0, sha($0)) })

        cases = []
        registerPhase1()
        registerPhase2()
        registerPhase3()
        registerPhase4()
        registerUpdates()
        for extra in extraSuites { extra() }

        var failed = 0
        for c in cases {
            let start = Date()
            let outcome: String?
            do { outcome = try c.body() } catch { outcome = "error: \(error.localizedDescription)" }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let outcome { failed += 1; print("FAIL  \(c.name)  — \(outcome)") }
            else { print("PASS  \(c.name)  (\(ms) ms)") }
        }
        let changed = fixtures.filter { sha($0) != hashes[$0] }
        if !changed.isEmpty { failed += 1; print("FAIL  originals unchanged — \(changed.map(\.lastPathComponent))") }
        else { print("PASS  originals unchanged") }
        print("\n\(cases.count + 1 - failed)/\(cases.count + 1) passed")
        return failed == 0
    }

    /// Later phases add their checks here.
    static var extraSuites: [() -> Void] = []

    static func test(_ name: String, _ body: @escaping () throws -> String?) { cases.append(Case(name: name, body: body)) }

    // MARK: Fixtures

    static var photo: URL { dir.appendingPathComponent("Fixtures/photo.jpg") }
    static var guideNamed: URL { dir.appendingPathComponent("Fixtures/2026-12-01_PVPro_Angebot_v01.jpg") }
    static var parrot: URL { dir.appendingPathComponent("Fixtures/parrot.heic") }
    static var video: URL { dir.appendingPathComponent("Fixtures/clip.mp4") }
    static var tone: URL { dir.appendingPathComponent("Fixtures/tone.wav") }
    static var pdf2: URL { dir.appendingPathComponent("Fixtures/two-pages.pdf") }
    static var pdf6: URL { dir.appendingPathComponent("Fixtures/six-pages.pdf") }
    static var heavyPDF: URL { dir.appendingPathComponent("Fixtures/heavy.pdf") }

    static func makeFixtures() throws -> [URL] {
        let fx = dir.appendingPathComponent("Fixtures")
        try FileManager.default.createDirectory(at: fx, withIntermediateDirectories: true)
        let img = drawTestImage(width: 3000, height: 2000)
        let meta: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 52.37, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 9.73, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:01 10:00:00",
                                             kCGImagePropertyExifLensModel: "Test Lens"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TestCam", kCGImagePropertyTIFFModel: "T1"],
        ]
        try ImageKit.write(img, to: photo, quality: 0.95, metadata: meta)
        try FileManager.default.copyItem(at: photo, to: guideNamed)
        let animal = URL(fileURLWithPath: "/Library/User Pictures/Animals/Parrot.heic")
        if FileManager.default.fileExists(atPath: animal.path) {
            try FileManager.default.copyItem(at: animal.resolvingSymlinksInPath(), to: parrot)
        } else {
            try ImageKit.write(drawTestImage(width: 800, height: 800), to: parrot)
        }
        try MediaTools.ffmpeg(["-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30:duration=4",
                               "-f", "lavfi", "-i", "sine=frequency=440:duration=4",
                               "-c:v", "libx264", "-crf", "12", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", video.path])
        try MediaTools.ffmpeg(["-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono:d=1", "-f", "lavfi", "-i", "sine=frequency=330:duration=2:sample_rate=48000",
                               "-filter_complex", "[0][1][0]concat=n=3:v=0:a=1", "-c:a", "pcm_s16le", tone.path])
        try writePDF(pages: 2, to: pdf2, withPhoto: false)
        try writePDF(pages: 6, to: pdf6, withPhoto: false)
        try writeHeavyPDF(to: heavyPDF)
        return [photo, guideNamed, parrot, video, tone, pdf2, pdf6, heavyPDF]
    }

    static func drawTestImage(width: Int, height: Int) -> CGImage {
        ImageKit.draw(width: width, height: height) { ctx in
            let colors = [CGColor(srgbRed: 0.1, green: 0.3, blue: 0.6, alpha: 1), CGColor(srgbRed: 0.9, green: 0.7, blue: 0.3, alpha: 1)]
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: width, y: height), options: [])
            // Noise so JPEG sizes behave like a real photo.
            var seed: UInt64 = 42
            for _ in 0..<4000 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let x = Double(seed % UInt64(width)), y = Double((seed >> 20) % UInt64(height))
                ctx.setFillColor(CGColor(srgbRed: Double(seed % 255) / 255, green: Double((seed >> 8) % 255) / 255, blue: 0.5, alpha: 0.6))
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: 30, height: 30))
            }
        }
    }

    /// A PDF with a large embedded photo, like a scanned or exported brochure.
    static func writeHeavyPDF(to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw DragError(raw: "pdf context") }
        let img = drawTestImage(width: 4000, height: 2700)
        for _ in 0..<2 {
            ctx.beginPDFPage(nil)
            ctx.draw(img, in: CGRect(x: 40, y: 400, width: 500, height: 338))
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    static func writePDF(pages: Int, to url: URL, withPhoto: Bool) throws {
        let doc = PDFDocument()
        for i in 0..<pages {
            let page = NSImage(size: NSSize(width: 595, height: 842))
            page.lockFocus()
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 595, height: 842).fill()
            if withPhoto {
                NSImage(cgImage: drawTestImage(width: 2400, height: 1600), size: NSSize(width: 500, height: 333))
                    .draw(in: NSRect(x: 40, y: 400, width: 500, height: 333))
            }
            ("Seite \(i + 1)" as NSString).draw(at: NSPoint(x: 60, y: 760), withAttributes: [.font: NSFont.systemFont(ofSize: 40)])
            page.unlockFocus()
            if withPhoto, let p = PDFPage(image: page, options: [.compressionQuality: 1.0, .mediaBox: NSRect(x: 0, y: 0, width: 595, height: 842)]) {
                doc.insert(p, at: i)
            } else if let p = PDFPage(image: page) { doc.insert(p, at: i) }
        }
        guard doc.write(to: url) else { throw DragError(raw: "pdf fixture") }
    }

    // MARK: Helpers

    static func sha(_ url: URL) -> String {
        guard let d = try? Data(contentsOf: url) else { return "" }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    static func size(_ url: URL) -> (Int, Int)? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    static func runTool(_ id: String, _ inputs: [URL], _ opts: [String: String] = [:]) throws -> ToolResult {
        guard let tool = Registry.tool(id) else { throw DragError(raw: "no tool \(id)") }
        var values = Dictionary(uniqueKeysWithValues: tool.fields.map { ($0.key, $0.defaultValue) })
        values.merge(opts) { $1 }
        let r = try tool.run(inputs, Options(values: values))
        r.files.forEach(Naming.release)
        return r
    }

    static func expectImage(_ id: String, _ input: URL, _ opts: [String: String] = [:], ext: String, w: Int? = nil, h: Int? = nil) -> () throws -> String? {
        {
            let r = try runTool(id, [input], opts)
            guard let f = r.files.first else { return "no output" }
            guard f.pathExtension == ext else { return "ext \(f.pathExtension)" }
            guard let s = size(f) else { return "unreadable \(f.lastPathComponent)" }
            if let w, s.0 != w { return "width \(s.0) != \(w)" }
            if let h, s.1 != h { return "height \(s.1) != \(h)" }
            return nil
        }
    }

    static func probe(_ url: URL, _ entry: String) -> String {
        ((try? Shell.run("ffprobe", ["-v", "error", "-select_streams", "v:0", "-show_entries", entry, "-of", "csv=p=0", url.path])) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Phase 1 checks

    static func registerPhase1() {
        test("registry: unique ids, valid icons") {
            let ids = Registry.all.map(\.id)
            if Set(ids).count != ids.count { return "duplicate ids" }
            let bad = Registry.all.filter { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) == nil }
            return bad.isEmpty ? nil : "bad symbols: \(bad.map(\.id))"
        }
        test("registry: wheels by file type") {
            let img = Registry.tools(for: .tools, urls: [photo]).map(\.id)
            let vid = Registry.tools(for: .convert, urls: [video]).map(\.id)
            guard img.contains("img.compress"), img.contains("img.frame"), !img.contains("vid.compress") else { return "image tools \(img)" }
            guard vid.contains("vid.to.gif"), vid.contains("aud.to.mp3"), !vid.contains("vid.to.mp4") else { return "video convert \(vid)" }
            return Registry.tools(for: .tools, urls: [photo, video]).isEmpty ? nil : "mixed files should get no tools"
        }

        test("convert JPEG → WebP", expectImage("img.to.webp", photo, ext: "webp", w: 3000, h: 2000))
        test("convert JPEG → PNG", expectImage("img.to.png", photo, ext: "png", w: 3000))
        test("convert JPEG → HEIC", expectImage("img.to.heic", photo, ext: "heic", w: 3000))
        test("convert JPEG → AVIF", expectImage("img.to.avif", photo, ext: "avif", w: 3000))
        test("convert HEIC → JPEG", expectImage("img.to.jpg", parrot, ext: "jpg"))
        test("convert image → PDF") {
            let r = try runTool("img.to.pdf", [photo])
            return PDFDocument(url: r.files[0])?.pageCount == 1 ? nil : "pages"
        }
        test("compress to 300 KB (JPEG)") {
            let f = try runTool("img.compress", [photo], ["kb": "300"]).files[0]
            return fileSize(f) <= 300 * 1024 ? nil : "size \(fileSize(f))"
        }
        test("compress to 150 KB (WebP)") {
            let f = try runTool("img.compress", [photo], ["kb": "150", "format": "webp"]).files[0]
            return fileSize(f) <= 150 * 1024 && f.pathExtension == "webp" ? nil : "size \(fileSize(f)) \(f.pathExtension)"
        }
        test("resize longest side 1920", expectImage("img.resize", photo, ["mode": "long", "value": "1920"], ext: "jpg", w: 1920, h: 1280))
        test("resize 50 %", expectImage("img.resize", photo, ["mode": "percent", "value": "50"], ext: "jpg", w: 1500, h: 1000))
        test("social sizes: Post + Story") {
            let r = try runTool("img.frame", [photo], ["size": "all"])
            let sizes = r.files.compactMap(size).map { "\($0.0)x\($0.1)" }
            return sizes == ["1080x1080", "1080x1350", "1080x1920"] ? nil : "sizes \(sizes)"
        }
        test("social size: custom colour, fill") {
            let r = try runTool("img.frame", [photo], ["size": "story", "bg": "custom", "hex": "#112233", "fit": "fill"])
            return size(r.files[0]).map { $0 == (1080, 1920) } == true ? nil : "size"
        }
        test("remove background (Vision)") {
            let f = try runTool("img.removebg", [parrot]).files[0]
            let img = try ImageKit.load(f)
            guard ImageKit.hasAlpha(img) else { return "no alpha" }
            // The top-right corner (green leaves in the photo) should now be transparent.
            let px = ImageKit.draw(width: 1, height: 1) {
                $0.draw(img, in: CGRect(x: -(img.width - 1), y: -(img.height - 1), width: img.width, height: img.height))
            }
            let data = px.dataProvider!.data! as Data
            return data[3] < 20 ? nil : "corner alpha \(data[3])"
        }
        test("strip metadata (GPS, camera)") {
            guard ImageTools.hasPrivateData(photo) else { return "fixture has no metadata" }
            let f = try runTool("img.strip", [photo]).files[0]
            if ImageTools.hasPrivateData(f) { return "metadata still there" }
            return size(f).map { $0 == (3000, 2000) } == true ? nil : "size changed"
        }
        test("images → one A4 PDF") {
            let r = try runTool("img.pdf", [photo, parrot], ["page": "a4"])
            return PDFDocument(url: r.files[0])?.pageCount == 2 ? nil : "pages"
        }

        test("video → MOV") {
            let f = try runTool("vid.to.mov", [video]).files[0]
            return Shell.duration(f) > 3.5 ? nil : "duration \(Shell.duration(f))"
        }
        test("video → GIF") {
            let f = try runTool("vid.to.gif", [video]).files[0]
            return size(f)?.0 == 480 ? nil : "gif size \(String(describing: size(f)))"
        }
        test("video → MP3 (audio only)") {
            let f = try runTool("aud.to.mp3", [video]).files[0]
            return Shell.hasAudio(f) && probe(f, "stream=width").isEmpty ? nil : "not audio-only"
        }
        test("WAV → FLAC") {
            let f = try runTool("aud.to.flac", [tone]).files[0]
            return abs(Shell.duration(f) - 4) < 0.2 ? nil : "duration \(Shell.duration(f))"
        }
        test("compress video to 720p") {
            let r = try runTool("vid.compress", [video], ["quality": "31", "height": "720"])
            guard let f = r.files.first else { return r.note == nil ? "no output, no note" : nil }
            return probe(f, "stream=height") == "720" && fileSize(f) < fileSize(video) ? nil : "height \(probe(f, "stream=height"))"
        }
        test("trim video 1s → 3s") {
            let f = try runTool("media.trim", [video], ["start": "0:01", "end": "0:03"]).files[0]
            return abs(Shell.duration(f) - 2) < 0.3 ? nil : "duration \(Shell.duration(f))"
        }
        test("trim rejects end before start") {
            do { _ = try runTool("media.trim", [video], ["start": "3", "end": "1"]); return "accepted" } catch { return nil }
        }
        test("normalize + cut silent ends") {
            let f = try runTool("media.normalize", [tone], ["silence": "1"]).files[0]
            return abs(Shell.duration(f) - 2) < 0.4 ? nil : "duration \(Shell.duration(f))"
        }
        test("normalize video keeps picture") {
            let f = try runTool("media.normalize", [video]).files[0]
            return probe(f, "stream=width") == "1280" && Shell.hasAudio(f) ? nil : "streams"
        }
        test("mute video") {
            let f = try runTool("vid.mute", [video]).files[0]
            return Shell.hasAudio(f) ? "still has audio" : nil
        }

        test("merge PDFs (2 + 6 pages)") {
            let r = try runTool("pdf.merge", [pdf2, pdf6])
            return PDFDocument(url: r.files[0])?.pageCount == 8 ? nil : "pages"
        }
        test("compress PDF with photos (medium)") {
            let r = try runTool("pdf.compress", [heavyPDF])
            guard let f = r.files.first else { return "no output: \(r.note ?? "")" }
            return fileSize(f) < fileSize(heavyPDF) / 2 && PDFDocument(url: f)?.pageCount == 2 ? nil : "\(fileSize(heavyPDF)) → \(fileSize(f))"
        }
        test("compress small PDF says it is small") {
            let r = try runTool("pdf.compress", [pdf2])
            return r.files.isEmpty && r.note != nil ? nil : "made \(r.files.count) files"
        }
        test("PDF pages → PNG (2 pages, no folder)") {
            let r = try runTool("pdf.to.png", [pdf2])
            return r.files.count == 2 && r.files.allSatisfy { $0.deletingLastPathComponent() == pdf2.deletingLastPathComponent() } ? nil : "files \(r.files.count)"
        }
        test("PDF pages → JPEG (6 pages get a folder)") {
            let r = try runTool("pdf.to.jpg", [pdf6])
            return r.files.count == 6 && r.files[0].deletingLastPathComponent() != pdf6.deletingLastPathComponent() ? nil : "layout"
        }

        test("naming: guide name keeps version, then v02") {
            let a = try runTool("img.to.webp", [guideNamed]).files[0].lastPathComponent
            let b = try runTool("img.to.webp", [guideNamed]).files[0].lastPathComponent
            return a == "2026-12-01_PVPro_Angebot_v01.webp" && b == "2026-12-01_PVPro_Angebot_v02.webp" ? nil : "\(a) / \(b)"
        }
        test("naming: new file gets date_entity_topic_v01") {
            let u = Naming.output(for: URL(fileURLWithPath: "/x/01 العمل/Taqa Solar/02_السوشيال_ميديا/My Photo (1) final.jpg"),
                                  ext: "jpg", tag: "Story", in: dir)
            Naming.release(u)
            return u.lastPathComponent == "\(Naming.today())_Taqa-Solar_My-Photo-Story_v01.jpg" ? nil : u.lastPathComponent
        }
        test("naming: simple mode") {
            Settings.shared.namingMode = "simple"
            defer { Settings.shared.namingMode = "guide" }
            let f = try runTool("img.to.png", [photo]).files[0].lastPathComponent
            return f == "photo-2.png" || f == "photo.png" ? nil : f
        }
        test("actions available for any file") {
            let ids = Registry.tools(for: .actions, urls: [pdf2]).map(\.id)
            return ids.contains("act.copypath") && ids.contains("act.float.new") ? nil : "\(ids)"
        }
    }
}
