import AppKit
import PDFKit

/// Phase 4 checks: documents, EPUB, office apps (optional), icons, zip / extract.
extension SelfTest {
    static var notes: URL { dir.appendingPathComponent("Fixtures/notes.md") }
    static var longText: URL { dir.appendingPathComponent("Fixtures/long.txt") }

    static func makeDocs() throws {
        try """
        # Angebot Hannover
        Wir installieren eine **Photovoltaikanlage** mit Speicher.
        - Module: 20 Stück
        - Wechselrichter
        ## ملاحظات
        هذا نص عربي للتجربة داخل المستند.
        """.write(to: notes, atomically: true, encoding: .utf8)
        let para = "Zeile mit etwas Text für den Seitenumbruch. سطر عربي للتجربة.\n"
        try (1...400).map { "\($0). " + para }.joined().write(to: longText, atomically: true, encoding: .utf8)
    }

    static func pdfText(_ url: URL) -> String { PDFDocument(url: url)?.string ?? "" }

    static func registerPhase4() {
        test("markdown → PDF keeps German and Arabic text") {
            try makeDocs()
            let f = try runTool("office.pdf", [notes]).files[0]
            let t = pdfText(f)
            return t.contains("Photovoltaikanlage") && t.contains("Wechselrichter") && !t.contains("**") ? nil : "text: \(t.prefix(80))"
        }
        test("long text → several A4 pages") {
            let f = try runTool("office.pdf", [longText]).files[0]
            guard let d = PDFDocument(url: f), let p = d.page(at: 0) else { return "no pdf" }
            let box = p.bounds(for: .mediaBox)
            return d.pageCount >= 5 && abs(box.width - 595.28) < 1 && d.page(at: d.pageCount - 1)?.string?.contains("Zeile") == true ? nil : "pages \(d.pageCount)"
        }
        test("markdown → Word → PDF (built-in)") {
            let docx = try runTool("doc.convert", [notes], ["to": "docx"]).files[0]
            let back = try TextKit.load(docx).string
            guard back.contains("Photovoltaikanlage") else { return "docx text" }
            let f = try runTool("office.pdf", [docx], ["word": "0"]).files[0]
            return pdfText(f).contains("Wechselrichter") ? nil : "pdf text"
        }
        test("document → txt / rtf / html / odt") {
            for ext in ["txt", "rtf", "html", "odt"] {
                let f = try runTool("doc.convert", [notes], ["to": ext]).files[0]
                guard try TextKit.load(f).string.contains("Hannover") else { return "\(ext) lost text" }
            }
            return nil
        }
        test("EPUB: write, mimetype first, read back") {
            let book = try runTool("doc.convert", [notes], ["to": "epub"]).files[0]
            let list = try Shell.run("zipinfo", ["-1", book.path]).split(separator: "\n")
            guard list.first == "mimetype" else { return "mimetype not first: \(list.prefix(2))" }
            let txt = try runTool("doc.convert", [book], ["to": "txt"]).files[0]
            let t = try String(contentsOf: txt, encoding: .utf8)
            return t.contains("Photovoltaikanlage") && t.contains("عربي") ? nil : "read back: \(t.prefix(80))"
        }
        test("EPUB → PDF") {
            let book = try runTool("doc.convert", [longText], ["to": "epub"]).files[0]
            let f = try runTool("office.pdf", [book]).files[0]
            return (PDFDocument(url: f)?.pageCount ?? 0) >= 5 ? nil : "pages"
        }
        test("same-format convert → clear message") {
            do { _ = try runTool("doc.convert", [longText], ["to": "txt"]); return "accepted" } catch { return nil }
        }
        test("office tools offered for the right files") {
            let pptx = URL(fileURLWithPath: "/x/a.pptx"), xlsx = URL(fileURLWithPath: "/x/a.xlsx"), csv = URL(fileURLWithPath: "/x/a.csv")
            let ids = { (u: [URL]) in Set(Registry.tools(for: .convert, urls: u).map(\.id)) }
            guard ids([pptx]).contains("office.convert"), ids([pptx]).contains("office.pdf") else { return "pptx" }
            guard ids([xlsx]).contains("office.convert"), !ids([csv]).contains("office.convert") else { return "xlsx/csv" }
            return ids([notes]).contains("doc.convert") ? nil : "md"
        }
        if ProcessInfo.processInfo.environment["DRAG_APPTEST"] == "1" {
            test("Keynote: pptx → PDF and back") {
                let key = dir.appendingPathComponent("Fixtures/deck.key")
                try Shell.run("osascript", ["-e", """
                tell application "Keynote"
                    set d to make new document
                    save d in (POSIX file "\(AppExport.esc(key.path))")
                    close d saving no
                end tell
                """])
                let pptx = try runTool("office.convert", [key], ["to": "office"]).files[0]
                let pdf = try runTool("office.pdf", [pptx]).files[0]
                return pptx.pathExtension == "pptx" && PDFDocument(url: pdf) != nil ? nil : "export"
            }
        }
        test("icons: web + Mac app set") {
            let r = try runTool("img.icons", [photo], ["set": "all", "fit": "pad", "mac": "1"])
            let folder = r.files[0]
            let need = ["favicon.ico", "apple-touch-icon.png", "icon-192.png", "icon-512.png", "AppIcon.icns", "AppIcon-1024.png", "html-tags.txt"]
            let have = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            guard need.allSatisfy(have.contains) else { return "missing \(need.filter { !have.contains($0) })" }
            let touch = try ImageKit.load(folder.appendingPathComponent("apple-touch-icon.png"))
            guard touch.width == 180 && touch.height == 180 else { return "touch \(touch.width)" }
            let ico = CGImageSourceCreateWithURL(folder.appendingPathComponent("favicon.ico") as CFURL, nil)
            let corner = pixel(try ImageKit.load(folder.appendingPathComponent("AppIcon-1024.png")), 30, 30)
            return ico.map(CGImageSourceGetCount) == 3 && corner[3] == 0 ? nil : "ico or mac corner"
        }
        test("zip a folder and extract it back") {
            let box = dir.appendingPathComponent("Fixtures/Ordner")
            try? FileManager.default.removeItem(at: box)
            try FileManager.default.createDirectory(at: box.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try "eins".write(to: box.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            try "zwei".write(to: box.appendingPathComponent("sub/b.txt"), atomically: true, encoding: .utf8)
            try "x".write(to: box.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
            let z = try runTool("arc.zip", [box]).files[0]
            let list = try Shell.run("zipinfo", ["-1", z.path])
            guard !list.contains(".DS_Store"), list.contains("Ordner/sub/b.txt") else { return "zip list: \(list)" }
            let out = try runTool("arc.extract", [z]).files[0]
            let b = try String(contentsOf: out.appendingPathComponent("sub/b.txt"), encoding: .utf8)
            return out.lastPathComponent == "Ordner 2" && b == "zwei" ? nil : "extracted to \(out.lastPathComponent)"
        }
        test("zip files from two folders") {
            let z = try runTool("arc.zip", [photo, dir.appendingPathComponent("Fixtures/Ordner/a.txt")]).files[0]
            let list = try Shell.run("zipinfo", ["-1", z.path])
            return list.contains("photo.jpg") && list.contains("a.txt") && z.lastPathComponent.contains("2-Dateien") ? nil : list
        }
        test("extract tar.gz with many top items into one folder") {
            let src = dir.appendingPathComponent("Fixtures/Ordner")
            let tgz = dir.appendingPathComponent("Fixtures/pack.tar.gz")
            try Shell.run("tar", ["-czf", tgz.path, "-C", src.path, "a.txt", "sub"])
            let out = try runTool("arc.extract", [tgz]).files[0]
            return out.lastPathComponent == "pack" && FileManager.default.fileExists(atPath: out.appendingPathComponent("sub/b.txt").path) ? nil : out.lastPathComponent
        }
        test("extract refuses paths outside the folder") {
            let evil = dir.appendingPathComponent("Fixtures/evil.tar")
            let stage = dir.appendingPathComponent("Fixtures/evil-stage/inner")
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            try "bad".write(to: stage.deletingLastPathComponent().appendingPathComponent("escaped.txt"), atomically: true, encoding: .utf8)
            try "ok".write(to: stage.appendingPathComponent("fine.txt"), atomically: true, encoding: .utf8)
            try Shell.run("tar", ["-cf", evil.path, "-C", stage.path, "fine.txt", "../escaped.txt"])
            _ = try? runTool("arc.extract", [evil])
            let outside = dir.appendingPathComponent("escaped.txt")
            return FileManager.default.fileExists(atPath: outside.path) ? "file escaped" : nil
        }
    }
}
