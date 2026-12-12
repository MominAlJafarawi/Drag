import AppKit
import ImageIO
import UniformTypeIdentifiers

/// App and web icons from one picture, and zip / unzip.
enum FileTools {
    static var all: [Tool] { [icons, zip, extract] }

    // MARK: Icons

    static let icons = Tool(
        id: "img.icons", wheel: .convert, ar: "أيقونات", en: "Icons", symbol: "app.badge",
        accepts: { k, _ in k == [.image] },
        fields: [
            OptionField(key: "set", label: T("لشو", "For"), kind: .choice([
                ("all", T("الكل", "All")), ("web", T("موقع (favicon وأيقونات الموبايل)", "Website (favicon, phone icons)")),
                ("app", T("برنامج ماك (icns)", "Mac app (icns)"))]), defaultValue: "all"),
            OptionField(key: "fit", label: T("إذا الصورة مش مربعة", "If not square"), kind: .choice([
                ("pad", T("حطها بالنص مع فراغ شفاف", "Centre it with clear space")), ("crop", T("قص من النص", "Crop the centre"))]), defaultValue: "pad"),
            OptionField(key: "mac", label: T("شكل ماك للبرنامج (مربع مدوّر)", "Mac shape for the app icon (rounded square)"), kind: .toggle, defaultValue: "1"),
        ]
    ) { inputs, o in
        let src = inputs[0]
        let square = squared(try ImageKit.load(src), crop: o.string("fit") == "crop")
        let folder = Naming.folderForMany(source: src, tag: "Icons")
        let set = o.string("set")
        if set != "app" {
            try writePNG(ImageKit.scaled(square, width: 180, height: 180), to: folder.appendingPathComponent("apple-touch-icon.png"))
            for s in [192, 512] { try writePNG(ImageKit.scaled(square, width: s, height: s), to: folder.appendingPathComponent("icon-\(s).png")) }
            try writePNG(ImageKit.scaled(square, width: 32, height: 32), to: folder.appendingPathComponent("favicon-32.png"))
            try writeICO([16, 32, 48].map { ImageKit.scaled(square, width: $0, height: $0) }, to: folder.appendingPathComponent("favicon.ico"))
            let html = """
            <link rel="icon" href="/favicon.ico" sizes="any">
            <link rel="icon" type="image/png" href="/favicon-32.png" sizes="32x32">
            <link rel="apple-touch-icon" href="/apple-touch-icon.png">
            """
            try html.write(to: folder.appendingPathComponent("html-tags.txt"), atomically: true, encoding: .utf8)
        }
        if set != "web" {
            let art = o.flag("mac") ? macShape(square) : square
            let iconset = Temp.dir.appendingPathComponent(UUID().uuidString + ".iconset")
            defer { try? FileManager.default.removeItem(at: iconset) }
            try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
            for s in [16, 32, 128, 256, 512] {
                try writePNG(ImageKit.scaled(art, width: s, height: s), to: iconset.appendingPathComponent("icon_\(s)x\(s).png"))
                try writePNG(ImageKit.scaled(art, width: s * 2, height: s * 2), to: iconset.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
            }
            try Shell.run("iconutil", ["-c", "icns", iconset.path, "-o", folder.appendingPathComponent("AppIcon.icns").path])
            try writePNG(ImageKit.scaled(art, width: 1024, height: 1024), to: folder.appendingPathComponent("AppIcon-1024.png"))
        }
        return ToolResult(files: [folder])
    }

    static func squared(_ img: CGImage, crop: Bool) -> CGImage {
        let w = img.width, h = img.height
        guard w != h else { return img }
        if crop {
            let s = min(w, h)
            return img.cropping(to: CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)) ?? img
        }
        let s = max(w, h)
        return ImageKit.draw(width: s, height: s) { ctx in
            ctx.draw(img, in: CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
        }
    }

    /// Apple's icon grid: art inset to 824/1024 with rounded corners and a soft shadow.
    static func macShape(_ img: CGImage) -> CGImage {
        ImageKit.draw(width: 1024, height: 1024) { ctx in
            let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
            let path = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.3))
            ctx.addPath(path); ctx.setFillColor(.white); ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(path); ctx.clip()
            ctx.draw(img, in: rect)
        }
    }

    static func writePNG(_ img: CGImage, to url: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw DragError("ما قدرت أحفظ \(url.lastPathComponent)", "Cannot save \(url.lastPathComponent)")
        }
        CGImageDestinationAddImage(d, img, nil)
        guard CGImageDestinationFinalize(d) else { throw DragError("فشل حفظ \(url.lastPathComponent)", "Saving \(url.lastPathComponent) failed") }
    }

    static func writeICO(_ images: [CGImage], to url: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, "com.microsoft.ico" as CFString, images.count, nil) else {
            throw DragError("ما قدرت أعمل favicon.ico", "Cannot create favicon.ico")
        }
        images.forEach { CGImageDestinationAddImage(d, $0, nil) }
        guard CGImageDestinationFinalize(d) else { throw DragError("فشل حفظ favicon.ico", "Saving favicon.ico failed") }
    }

    // MARK: Zip

    static let zip = Tool(
        id: "arc.zip", wheel: .actions, ar: "اضغط zip", en: "Zip", symbol: "doc.zipper",
        accepts: Accept.anything
    ) { inputs, _ in
        let first = inputs[0]
        let dest = Naming.output(for: first, ext: "zip", tag: inputs.count > 1 ? "\(inputs.count)-Dateien" : nil)
        let parents = Set(inputs.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        var cwd = first.deletingLastPathComponent()
        var staging: URL?
        if parents.count > 1 {
            // Files from different folders: gather links in one place first.
            let s = Temp.dir.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: s, withIntermediateDirectories: true)
            for u in inputs { try FileManager.default.createSymbolicLink(at: s.appendingPathComponent(uniqueName(u.lastPathComponent, in: s)), withDestinationURL: u) }
            staging = s; cwd = s
        }
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
        let names = staging.map { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] } ?? inputs.map(\.lastPathComponent)
        let tmp = Temp.file("zip")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Shell.run("zip", ["-rqX", tmp.path] + names + ["-x", "*.DS_Store", "*/._*", "._*", "__MACOSX/*"], in: cwd)
        try FileManager.default.moveItem(at: tmp, to: dest)
        let before = inputs.reduce(0) { $0 + folderSize($1) }
        return ToolResult(files: [dest], note: "\(formatBytes(before)) → \(formatBytes(fileSize(dest)))")
    }

    static func folderSize(_ url: URL) -> Int {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return fileSize(url) }
        var total = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        while let u = e?.nextObject() as? URL { total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return total
    }

    // MARK: Extract

    static let extract = Tool(
        id: "arc.extract", wheel: .actions, ar: "فك الضغط", en: "Extract", symbol: "shippingbox.and.arrow.backward",
        accepts: Accept.all(.archive)
    ) { inputs, _ in
        var out: [URL] = []
        for src in inputs {
            let parent = Naming.folder(for: src)
            let work = parent.appendingPathComponent(".drag-extract-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            do {
                // bsdtar reads zip, 7z, rar, tar, gz… and refuses paths that leave the folder.
                try Shell.run("tar", ["-xf", src.path, "-C", work.path, "--exclude", "__MACOSX", "--exclude", "._*", "--exclude", ".DS_Store"])
            } catch {
                try? FileManager.default.removeItem(at: work)
                let m = error.localizedDescription.lowercased()
                if m.contains("passphrase") || m.contains("encrypt") || m.contains("password") {
                    throw DragError("الملف عليه كلمة سر. افتحه بـ Finder.", "The archive has a password. Open it in Finder.")
                }
                throw error
            }
            let items = (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
            if items.count == 1 {
                // One folder or file inside: put it straight next to the archive.
                let dest = parent.appendingPathComponent(uniqueName(items[0], in: parent))
                try FileManager.default.moveItem(at: work.appendingPathComponent(items[0]), to: dest)
                try? FileManager.default.removeItem(at: work)
                out.append(dest)
            } else {
                var base = src.deletingPathExtension()
                if base.pathExtension.lowercased() == "tar" { base = base.deletingPathExtension() }
                let dest = parent.appendingPathComponent(uniqueName(base.lastPathComponent, in: parent))
                try FileManager.default.moveItem(at: work, to: dest)
                out.append(dest)
            }
        }
        return ToolResult(files: out)
    }

    /// "name", "name 2", "name 3"… whichever is free.
    static func uniqueName(_ name: String, in dir: URL) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent(name).path) else { return name }
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var i = 2
        while true {
            let n = ext.isEmpty ? "\(stem) \(i)" : "\(stem) \(i).\(ext)"
            if !fm.fileExists(atPath: dir.appendingPathComponent(n).path) { return n }
            i += 1
        }
    }
}
