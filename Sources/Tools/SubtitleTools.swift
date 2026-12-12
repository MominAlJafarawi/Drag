import AppKit
import AVFoundation
import QuartzCore

/// Captions for reels: speech → SRT with local Whisper, and burning SRT into the picture.
enum SubtitleTools {
    static var all: [Tool] { [makeSRT, burn] }

    static var modelPath: String? {
        let dirs = [Recipes.dataDir.appendingPathComponent("Models"),
                    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Drag/Models")]
        for d in dirs {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
            if let f = files.filter({ $0.hasPrefix("ggml-") && $0.hasSuffix(".bin") }).sorted().first { return d.appendingPathComponent(f).path }
        }
        return nil
    }

    // MARK: Speech → SRT

    static let langField = OptionField(key: "lang", label: T("لغة الكلام", "Spoken language"), kind: .choice([
        ("auto", T("تلقائي", "Automatic")), ("ar", "العربية"), ("de", "Deutsch"), ("en", "English")]), defaultValue: "auto")
    static let shortField = OptionField(key: "short", label: T("سطور قصيرة (للريلز)", "Short lines (for reels)"), kind: .toggle, defaultValue: "1")

    static let makeSRT = Tool(
        id: "sub.srt", wheel: .tools, ar: "ترجمة مكتوبة", en: "Subtitles", symbol: "captions.bubble",
        accepts: MediaTools.media, fields: [langField, shortField]
    ) { inputs, o in
        var out: [URL] = []
        for src in inputs {
            let dest = Naming.output(for: src, ext: "srt")
            try transcribe(src, to: dest, lang: o.string("lang"), short: o.flag("short"))
            out.append(dest)
        }
        return ToolResult(files: out, note: T("راجع النص قبل النشر", "Check the text before posting"))
    }

    static func transcribe(_ src: URL, to dest: URL, lang: String, short: Bool) throws {
        guard let model = modelPath else {
            throw DragError("موديل Whisper مش موجود بـ Application Support/Drag/Models", "Whisper model missing in Application Support/Drag/Models")
        }
        guard Shell.hasAudio(src) else { throw DragError("الملف ما فيه صوت", "This file has no audio") }
        let wav = Temp.file("wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try MediaTools.ffmpeg(["-i", src.path, "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wav.path])
        let base = Temp.file("txt").deletingPathExtension()
        var args = ["-m", model, "-f", wav.path, "-l", lang, "-osrt", "-of", base.path, "-np",
                    "-t", String(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))]
        if short { args += ["-ml", "42", "-sow"] }
        try Shell.run("whisper-cli", args)
        let made = base.appendingPathExtension("srt")
        guard FileManager.default.fileExists(atPath: made.path) else { throw DragError("فشل التفريغ", "Transcription failed") }
        let cues = SRT.parse((try? String(contentsOf: made, encoding: .utf8)) ?? "")
        try? FileManager.default.removeItem(at: made)
        guard !cues.isEmpty else { throw DragError("ما انسمع كلام واضح بالملف", "No clear speech found") }
        try SRT.write(cues, to: dest)
    }

    // MARK: Burn subtitles into the video

    static let burn = Tool(
        id: "sub.burn", wheel: .tools, ar: "حرق الترجمة", en: "Burn subtitles", symbol: "captions.bubble.fill",
        accepts: { k, u in
            let videos = k.filter { $0 == .video }.count
            let srts = u.filter { $0.pathExtension.lowercased() == "srt" }.count
            return videos == 1 && (k.count == 1 || (k.count == 2 && srts == 1))
        },
        fields: [
            langField, shortField,
            OptionField(key: "style", label: T("الشكل", "Style"), kind: .choice([
                ("box", T("أبيض على شريط أسود", "White on dark box")), ("outline", T("أبيض بحدود", "White with outline")),
                ("yellow", T("أصفر بحدود", "Yellow with outline"))]), defaultValue: "box"),
            OptionField(key: "pos", label: T("المكان", "Position"), kind: .choice([
                ("bottom", T("تحت", "Bottom")), ("middle", T("تحت النص بشوي (ريلز)", "Lower middle (reels)"))]), defaultValue: "middle"),
            OptionField(key: "size", label: T("حجم الخط", "Text size"), kind: .choice([
                ("s", T("صغير", "Small")), ("m", T("وسط", "Medium")), ("l", T("كبير", "Large"))]), defaultValue: "m"),
        ]
    ) { inputs, o in
        guard let video = inputs.first(where: { FileKind.of($0) == .video }) else { throw DragError("لازم فيديو", "A video is needed") }
        var files: [URL] = []
        let srtURL: URL
        if let given = inputs.first(where: { $0.pathExtension.lowercased() == "srt" }) {
            srtURL = given
        } else {
            srtURL = Naming.output(for: video, ext: "srt")
            try transcribe(video, to: srtURL, lang: o.string("lang"), short: o.flag("short"))
            files.append(srtURL)
        }
        let cues = SRT.parse(try String(contentsOf: srtURL, encoding: .utf8))
        guard !cues.isEmpty else { throw DragError("ملف الترجمة فاضي", "The subtitle file is empty") }
        let dest = Naming.output(for: video, ext: "mp4", tag: "Untertitel")
        try burnIn(video, cues: cues, to: dest, style: o.string("style"), position: o.string("pos"), size: o.string("size"))
        files.insert(dest, at: 0)
        return ToolResult(files: files)
    }

    /// Draws the captions with Core Animation over the video and exports with AVFoundation.
    static func burnIn(_ src: URL, cues: [SRT.Cue], to dest: URL, style: String, position: String, size: String) throws {
        let asset = AVURLAsset(url: src)
        guard let track = asset.tracks(withMediaType: .video).first else { throw DragError("ما في صورة بالفيديو", "No video track") }
        let natural = track.naturalSize.applying(track.preferredTransform)
        let render = CGSize(width: abs(natural.width), height: abs(natural.height))
        let comp = AVMutableVideoComposition(propertiesOf: asset)
        comp.renderSize = render

        let parent = CALayer(), videoLayer = CALayer()
        parent.frame = CGRect(origin: .zero, size: render)
        videoLayer.frame = parent.frame
        parent.addSublayer(videoLayer)
        let short = min(render.width, render.height)
        let fontSize = short * (size == "s" ? 0.045 : size == "l" ? 0.075 : 0.058)
        for cue in cues { parent.addSublayer(captionLayer(cue, render: render, fontSize: fontSize, style: style, position: position)) }
        parent.isGeometryFlipped = false
        comp.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw DragError("ما قدرت أبلّش التصدير", "Cannot start export")
        }
        export.videoComposition = comp
        export.outputURL = dest
        export.outputFileType = .mp4
        let done = DispatchSemaphore(value: 0)
        export.exportAsynchronously { done.signal() }
        done.wait()
        guard export.status == .completed else {
            throw DragError("فشل التصدير: \(export.error?.localizedDescription ?? "")", "Export failed: \(export.error?.localizedDescription ?? "")")
        }
    }

    static func captionLayer(_ cue: SRT.Cue, render: CGSize, fontSize: CGFloat, style: String, position: String) -> CALayer {
        let color: NSColor = style == "yellow" ? NSColor(red: 1, green: 0.86, blue: 0.2, alpha: 1) : .white
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.baseWritingDirection = cue.text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } ? .rightToLeft : .natural
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
                                                    .foregroundColor: color, .paragraphStyle: para]
        if style != "box" { attrs[.strokeColor] = NSColor.black; attrs[.strokeWidth] = -4 }
        let text = NSAttributedString(string: cue.text, attributes: attrs)
        let maxW = render.width * 0.86
        let bounds = text.boundingRect(with: CGSize(width: maxW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let padX = fontSize * 0.5, padY = fontSize * 0.25
        let w = min(maxW, ceil(bounds.width)) + 2 * padX, h = ceil(bounds.height) + 2 * padY
        let y = position == "middle" ? render.height * 0.22 : render.height * 0.07

        // Draw the caption into a bitmap ourselves: CATextLayer text does not render during export.
        let scale: CGFloat = 2
        let img = ImageKit.draw(width: Int(w * scale), height: Int(h * scale)) { ctx in
            ctx.scaleBy(x: scale, y: scale)
            if style == "box" {
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.72).cgColor)
                ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: fontSize * 0.3,
                                   cornerHeight: fontSize * 0.3, transform: nil))
                ctx.fillPath()
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            text.draw(with: CGRect(x: padX, y: padY, width: w - 2 * padX, height: h - 2 * padY),
                      options: [.usesLineFragmentOrigin])
            NSGraphicsContext.restoreGraphicsState()
        }
        let box = CALayer()
        box.frame = CGRect(x: (render.width - w) / 2, y: y, width: w, height: h)
        box.contents = img
        box.contentsGravity = .resize
        box.opacity = 0
        let show = CABasicAnimation(keyPath: "opacity")
        show.fromValue = 1
        show.toValue = 1
        show.beginTime = AVCoreAnimationBeginTimeAtZero + cue.start
        show.duration = max(0.05, cue.end - cue.start)
        show.isRemovedOnCompletion = false
        show.fillMode = .removed
        box.add(show, forKey: "show")
        return box
    }
}

/// Minimal SRT reading and writing.
enum SRT {
    struct Cue: Equatable { var start: Double; var end: Double; var text: String }

    static func parse(_ s: String) -> [Cue] {
        let blocks = s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        return blocks.compactMap { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count == 2, let a = time(parts[0]), let b = time(parts[1]) else { return nil }
            let text = lines[(timeIndex + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : Cue(start: a, end: b, text: text)
        }
    }

    static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let p = t.split(separator: ":")
        guard p.count == 3, let h = Double(p[0]), let m = Double(p[1]), let sec = Double(p[2]) else { return nil }
        return h * 3600 + m * 60 + sec
    }

    static func stamp(_ v: Double) -> String {
        let ms = Int((v * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    static func write(_ cues: [Cue], to url: URL) throws {
        let body = cues.enumerated().map { i, c in "\(i + 1)\n\(stamp(c.start)) --> \(stamp(c.end))\n\(c.text)\n" }.joined(separator: "\n")
        try body.write(to: url, atomically: true, encoding: .utf8)
    }
}
