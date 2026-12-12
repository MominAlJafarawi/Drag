import AppKit
import CoreImage
import PDFKit

/// Phase 2 checks: text, QR, faces, collage, logo, drawing, recipes.
extension SelfTest {
    static var textImage: URL { dir.appendingPathComponent("Fixtures/text.png") }
    static var arabicImage: URL { dir.appendingPathComponent("Fixtures/arabic.png") }
    static var qrImage: URL { dir.appendingPathComponent("Fixtures/qr.png") }
    static var logoFile: URL { dir.appendingPathComponent("Fixtures/logo.png") }

    static func textPicture(_ text: String, rtl: Bool) -> CGImage {
        ImageKit.draw(width: 1600, height: 500) { ctx in
            ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 500))
            let style = NSMutableParagraphStyle()
            style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            let attr = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 90, weight: .semibold), .foregroundColor: NSColor.black, .paragraphStyle: style])
            ctx.textPosition = CGPoint(x: 80, y: 200)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
    }

    static func makePhase2Fixtures() throws {
        try ImageKit.write(textPicture("Angebot Hannover 2026", rtl: false), to: textImage)
        try ImageKit.write(textPicture("مرحبا بكم في الشركة", rtl: true), to: arabicImage)
        let qr = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("https://example.com/drag".utf8), "inputCorrectionLevel": "M"])!
        let big = qr.outputImage!.transformed(by: CGAffineTransform(scaleX: 20, y: 20))
        let qrCG = ImageKit.cgImage(big)!
        try ImageKit.write(ImageKit.draw(width: qrCG.width + 200, height: qrCG.height + 200) { ctx in
            ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: qrCG.width + 200, height: qrCG.height + 200))
            ctx.draw(qrCG, in: CGRect(x: 100, y: 100, width: qrCG.width, height: qrCG.height))
        }, to: qrImage)
        // Logo: a pure red disc on transparency.
        try ImageKit.write(ImageKit.draw(width: 400, height: 400) { ctx in
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 400, height: 400))
        }, to: logoFile)
    }

    /// RGBA of one pixel; (x, y) with origin bottom-left.
    static func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let one = ImageKit.draw(width: 1, height: 1) {
            $0.draw(img, in: CGRect(x: -x, y: -y, width: img.width, height: img.height))
        }
        let d = one.dataProvider!.data! as Data
        return [d[0], d[1], d[2], d[3]]
    }

    static func registerPhase2() {
        test("phase 2 fixtures") { try makePhase2Fixtures(); return nil }

        test("text from image (German, auto)") {
            let r = try runTool("vis.ocr", [textImage], ["lang": "auto", "save": "1"])
            let text = try String(contentsOf: r.files[0], encoding: .utf8)
            return text.contains("Angebot") && text.contains("Hannover") ? nil : "got: \(text.prefix(80))"
        }
        test("text from image (Arabic)") {
            let r = try runTool("vis.ocr", [arabicImage], ["lang": "ar", "save": "1"])
            let text = try String(contentsOf: r.files[0], encoding: .utf8)
            return text.contains("مرحبا") || text.contains("الشركة") ? nil : "got: \(text.prefix(80))"
        }
        test("text from scanned PDF") {
            let r = try runTool("vis.ocr", [pdf2], ["save": "1"])
            let text = try String(contentsOf: r.files[0], encoding: .utf8)
            return text.contains("Seite 1") && text.contains("Seite 2") ? nil : "got: \(text.prefix(80))"
        }
        test("text copied to clipboard") {
            _ = try runTool("vis.ocr", [textImage], ["save": "0"])
            return NSPasteboard.general.string(forType: .string)?.contains("Angebot") == true ? nil : "clipboard"
        }
        test("read QR code") {
            let r = try runTool("vis.qr", [qrImage])
            return r.note?.contains("https://example.com/drag") == true ? nil : "note \(r.note ?? "-")"
        }
        test("no QR → clear message") {
            do { _ = try runTool("vis.qr", [photo]); return "accepted" } catch { return nil }
        }
        test("hide faces: none in parrot → clear message") {
            do { _ = try runTool("vis.faces", [parrot]); return "accepted" } catch { return nil }
        }
        test("redactor changes only the covered box") {
            let img = try ImageKit.load(photo)
            let box = CGRect(x: 100, y: 100, width: 400, height: 300)
            let out = Redactor.apply(img, rects: [box], style: "black")
            let inside = pixel(out, 300, 250), outside = pixel(out, 1500, 1500), orig = pixel(img, 1500, 1500)
            return inside[0] < 5 && inside[1] < 5 && outside == orig ? nil : "inside \(inside) outside \(outside)/\(orig)"
        }
        test("pixelate and blur styles run") {
            let img = try ImageKit.load(photo)
            for style in ["pixel", "blur"] {
                let out = Redactor.apply(img, rects: [CGRect(x: 0, y: 0, width: 600, height: 600)], style: style)
                if out.width != img.width { return "\(style) size" }
            }
            return nil
        }
        test("drawing: arrow, box, text render") {
            let img = try ImageKit.load(photo)
            let marks = [Mark(kind: .box, points: [CGPoint(x: 100, y: 100), CGPoint(x: 900, y: 700)], color: .red),
                         Mark(kind: .arrow, points: [CGPoint(x: 1000, y: 1000), CGPoint(x: 2000, y: 1500)], color: .green),
                         Mark(kind: .text, points: [CGPoint(x: 200, y: 1600)], color: .white, text: "مرحبا Test")]
            let out = Annotator.render(img, marks: marks)
            let edge = pixel(out, 100, 400)
            return out.width == img.width && edge[0] > 200 && edge[1] < 60 ? nil : "box edge \(edge)"
        }
        test("collage grid of 3") {
            let f = try runTool("img.collage", [photo, parrot, textImage], ["layout": "grid", "width": "2160"]).files[0]
            return size(f).map { $0.0 == 2160 && $0.1 > 2000 } == true ? nil : "size \(String(describing: size(f)))"
        }
        test("collage row keeps whole images") {
            let f = try runTool("img.collage", [photo, textImage], ["layout": "row", "width": "2000", "gap": "0"]).files[0]
            // 3:2 and 3.2:1 side by side at width 2000 → height ≈ 2000 / (1.5 + 3.2) = 425
            return size(f).map { $0.0 == 2000 && abs($0.1 - 425) <= 2 } == true ? nil : "size \(String(describing: size(f)))"
        }
        test("logo bottom right") {
            let f = try runTool("img.logo", [photo], ["logo": logoFile.path, "pos": "br", "size": "20", "margin": "5", "opacity": "100"]).files[0]
            let img = try ImageKit.load(f)
            // Logo 600 px wide, margin 100 px → centre near (2300, 400).
            let c = pixel(img, 2300, 400), far = pixel(img, 300, 1700)
            return c[0] > 240 && c[1] < 20 && !(far[0] > 240 && far[1] < 20) ? nil : "centre \(c)"
        }
        test("logo without file → clear message") {
            do { _ = try runTool("img.logo", [photo], ["logo": ""]); return "accepted" } catch { return nil }
        }

        test("recipes: starters saved to data folder") {
            let store = Recipes.shared
            return store.list.count >= 2 && FileManager.default.fileExists(atPath: Recipes.fileURL.path) ? nil : "count \(store.list.count)"
        }
        test("recipe: product for social (remove BG → Post + Story)") {
            guard let r = Recipes.shared.list.first(where: { $0.name == "منتج للسوشيال" }) else { return "missing" }
            let before = Set((try? FileManager.default.contentsOfDirectory(atPath: Temp.dir.path)) ?? [])
            let out = try Recipes.run(r, [parrot])
            out.files.forEach(Naming.release)
            let sizes = out.files.compactMap(size).map { "\($0.0)x\($0.1)" }
            let names = out.files.map(\.lastPathComponent)
            let workLeft = Set((try? FileManager.default.contentsOfDirectory(atPath: Temp.dir.path)) ?? []).subtracting(before)
            guard sizes == ["1080x1080", "1080x1350", "1080x1920"] else { return "sizes \(sizes)" }
            guard names.allSatisfy({ $0.contains("parrot") && $0.contains("منتج-للسوشيال") }) else { return "names \(names)" }
            guard out.files.allSatisfy({ $0.deletingLastPathComponent() == parrot.deletingLastPathComponent() }) else { return "folder" }
            return workLeft.isEmpty ? nil : "work files left: \(workLeft.count)"
        }
        test("recipe: web images (1600 px → WebP ≤ 250 KB) into a folder") {
            guard var r = Recipes.shared.list.first(where: { $0.name == "صور للموقع" }) else { return "missing" }
            let folder = dir.appendingPathComponent("Website")
            r.folder = folder.path
            let out = try Recipes.run(r, [photo])
            out.files.forEach(Naming.release)
            guard let f = out.files.first else { return "no file" }
            return f.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path && f.pathExtension == "webp" && fileSize(f) <= 250 * 1024
                && size(f).map { $0.0 == 1600 } == true ? nil : "\(f.lastPathComponent) \(fileSize(f))"
        }
        test("recipe shows in the tools wheel") {
            let ids = Registry.tools(for: .tools, urls: [photo]).map(\.id)
            return ids.contains { $0.hasPrefix("recipe.") } ? nil : "no recipe tools"
        }
        test("recipes: unreadable file moved aside, not overwritten") {
            try Data("{broken".utf8).write(to: Recipes.fileURL)
            Recipes.shared.load()
            let aside = try FileManager.default.contentsOfDirectory(atPath: Recipes.dataDir.path).filter { $0.hasPrefix("recipes.unreadable") }
            return !aside.isEmpty && Recipes.shared.list.count >= 2 ? nil : "aside \(aside)"
        }
    }
}
