import Foundation

/// More video and audio edits: speed, reel format, split, frames, bleep.
enum VideoTools {
    static var all: [Tool] { [reframe, speed, split, frames, bleep, channels] }

    // MARK: Reel / post format

    static let reframe = Tool(
        id: "vid.reframe", wheel: .tools, ar: "مقاس ريل", en: "Reel format", symbol: "rectangle.portrait.arrowtriangle.2.outward",
        accepts: Accept.all(.video),
        fields: [
            OptionField(key: "ratio", label: T("المقاس", "Format"), kind: .choice([
                ("9:16", "Reel / Story 9:16 · 1080×1920"), ("4:5", "Post 4:5 · 1080×1350"),
                ("1:1", "Post 1:1 · 1080×1080"), ("16:9", "YouTube 16:9 · 1920×1080")]), defaultValue: "9:16"),
            OptionField(key: "fit", label: T("الفيديو", "Video"), kind: .choice([
                ("blur", T("كامل، والخلفية نفس الفيديو مغبّش", "Whole, blurred video behind")),
                ("crop", T("قص من النص ليعبّي", "Crop the centre to fill")),
                ("black", T("كامل مع خلفية سودا", "Whole on black"))]), defaultValue: "blur"),
        ]
    ) { inputs, o in
        let (w, h) = dims(o.string("ratio"))
        return try MediaTools.each(inputs, ext: "mp4", tag: o.string("ratio").replacingOccurrences(of: ":", with: "x")) { src, dst in
            let filter: String
            switch o.string("fit") {
            case "crop":
                filter = "[0:v]scale=\(w):\(h):force_original_aspect_ratio=increase,crop=\(w):\(h),setsar=1[v]"
            case "black":
                filter = "[0:v]scale=\(w):\(h):force_original_aspect_ratio=decrease,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2:black,setsar=1[v]"
            default:
                filter = "[0:v]split[a][b];[a]scale=\(w):\(h):force_original_aspect_ratio=increase,crop=\(w):\(h),gblur=sigma=30,eq=brightness=-0.06[bg];" +
                         "[b]scale=\(w):\(h):force_original_aspect_ratio=decrease[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2,setsar=1[v]"
            }
            try MediaTools.ffmpeg(["-i", src.path, "-filter_complex", filter, "-map", "[v]", "-map", "0:a?",
                                   "-c:v", "libx264", "-crf", "20", "-preset", "medium", "-pix_fmt", "yuv420p",
                                   "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", dst.path])
        }
    }

    static func dims(_ ratio: String) -> (Int, Int) {
        switch ratio {
        case "4:5": return (1080, 1350)
        case "1:1": return (1080, 1080)
        case "16:9": return (1920, 1080)
        default: return (1080, 1920)
        }
    }

    // MARK: Speed

    static let speed = Tool(
        id: "vid.speed", wheel: .tools, ar: "السرعة", en: "Speed", symbol: "gauge.with.dots.needle.67percent",
        accepts: MediaTools.media,
        fields: [OptionField(key: "factor", label: T("السرعة", "Speed"), kind: .choice([
            ("0.5", "0.5× " + T("(بطيء)", "(slow)")), ("0.75", "0.75×"), ("1.25", "1.25×"), ("1.5", "1.5×"),
            ("2", "2× " + T("(سريع)", "(fast)")), ("4", "4×")]), defaultValue: "1.5")]
    ) { inputs, o in
        let f = o.number("factor", 1.5)
        guard f >= 0.25 && f <= 8 else { throw DragError("السرعة لازم بين 0.25 و 8", "Speed must be 0.25–8") }
        return try MediaTools.each(inputs, ext: nil, tag: "\(o.string("factor"))x") { src, dst in
            let tempo = atempo(f)
            if FileKind.of(src) == .video {
                var args = ["-i", src.path, "-filter:v", "setpts=PTS/\(f)"]
                args += Shell.hasAudio(src) ? ["-filter:a", tempo, "-c:a", "aac", "-b:a", "192k"] : ["-an"]
                try MediaTools.ffmpeg(args + ["-c:v", "libx264", "-crf", "20", "-pix_fmt", "yuv420p", "-movflags", "+faststart", dst.path])
            } else {
                try MediaTools.ffmpeg(["-i", src.path, "-filter:a", tempo] + MediaTools.codecArgs(for: dst.pathExtension) + [dst.path])
            }
        }
    }

    /// atempo takes 0.5–2 per stage, so chain stages.
    static func atempo(_ f: Double) -> String {
        var rest = f, parts: [String] = []
        while rest > 2 { parts.append("atempo=2"); rest /= 2 }
        while rest < 0.5 { parts.append("atempo=0.5"); rest /= 0.5 }
        parts.append("atempo=\(rest)")
        return parts.joined(separator: ",")
    }

    // MARK: Split into parts

    static let split = Tool(
        id: "vid.split", wheel: .tools, ar: "قسّم", en: "Split", symbol: "square.split.2x1",
        accepts: { k, _ in k.count == 1 && (k[0] == .video || k[0] == .audio) },
        fields: [
            OptionField(key: "mode", label: T("قسّم حسب", "Split by"), kind: .choice([
                ("every", T("كل كذا ثانية", "Every N seconds")), ("at", T("عند أوقات معينة", "At given times"))]), defaultValue: "every"),
            OptionField(key: "every", label: T("طول كل جزء (ثانية)", "Part length (s)"), kind: .number(min: 1, max: 3600, unit: "s"), defaultValue: "60"),
            OptionField(key: "at", label: T("الأوقات (مثلاً 0:15, 0:40)", "Times (e.g. 0:15, 0:40)"), kind: .text(placeholder: "0:15, 0:40"), defaultValue: ""),
        ]
    ) { inputs, o in
        let src = inputs[0]
        let total = Shell.duration(src)
        guard total > 0 else { throw DragError("ما قدرت أعرف طول الملف", "Cannot read the duration") }
        var cuts: [Double]
        if o.string("mode") == "at" {
            cuts = o.string("at").split(separator: ",").compactMap { parseTime(String($0)) }.filter { $0 > 0 && $0 < total }.sorted()
            guard !cuts.isEmpty else { throw DragError("اكتب وقت وحد على الأقل جوّا طول الملف", "Enter at least one time inside the file") }
        } else {
            let every = max(1, o.number("every", 60))
            cuts = stride(from: every, to: total - 0.5, by: every).map { $0 }
            guard !cuts.isEmpty else { throw DragError("الملف أقصر من طول الجزء", "The file is shorter than one part") }
        }
        let bounds = [0] + cuts + [total]
        let folder = bounds.count - 1 >= 5 ? Naming.folderForMany(source: src, tag: "Teile") : nil
        var out: [URL] = []
        for i in 0..<(bounds.count - 1) {
            let dest = Naming.output(for: src, ext: src.pathExtension.lowercased(), part: i + 1, in: folder)
            var args = ["-ss", String(bounds[i]), "-i", src.path, "-t", String(bounds[i + 1] - bounds[i])]
            if FileKind.of(src) == .video {
                args += ["-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
            } else {
                args += MediaTools.codecArgs(for: dest.pathExtension)
            }
            try MediaTools.ffmpeg(args + [dest.path])
            out.append(dest)
        }
        return ToolResult(files: out, note: T("\(out.count) أجزاء", "\(out.count) parts"))
    }

    // MARK: Frames as pictures

    static let frames = Tool(
        id: "vid.frames", wheel: .tools, ar: "لقطات صور", en: "Frames", symbol: "photo.stack",
        accepts: Accept.all(.video),
        fields: [
            OptionField(key: "count", label: T("كم لقطة (موزعة على الفيديو)", "How many (spread out)"), kind: .number(min: 1, max: 100, unit: ""), defaultValue: "6"),
            OptionField(key: "format", label: T("الصيغة", "Format"), kind: .choice([("jpg", "JPEG"), ("png", "PNG")]), defaultValue: "jpg"),
        ]
    ) { inputs, o in
        var out: [URL] = []
        let count = max(1, Int(o.number("count", 6)))
        for src in inputs {
            let total = Shell.duration(src)
            guard total > 0 else { throw DragError("ما قدرت أعرف طول الفيديو", "Cannot read the duration") }
            let folder = count >= 5 ? Naming.folderForMany(source: src, tag: "Frames") : nil
            for i in 0..<count {
                let t = total * (Double(i) + 0.5) / Double(count)
                let dest = Naming.output(for: src, ext: o.string("format"), part: count > 1 ? i + 1 : nil, in: folder)
                try MediaTools.ffmpeg(["-ss", String(t), "-i", src.path, "-frames:v", "1", "-q:v", "2", dest.path])
                out.append(dest)
            }
        }
        return ToolResult(files: out)
    }

    // MARK: Bleep

    static let bleep = Tool(
        id: "media.bleep", wheel: .tools, ar: "بيب", en: "Bleep", symbol: "speaker.badge.exclamationmark",
        accepts: MediaTools.media,
        fields: [
            OptionField(key: "ranges", label: T("الأوقات (مثلاً 0:05-0:06, 0:12.5-0:13)", "Ranges (e.g. 0:05-0:06, 0:12.5-0:13)"),
                        kind: .text(placeholder: "0:05-0:06"), defaultValue: ""),
            OptionField(key: "sound", label: T("الصوت", "Sound"), kind: .choice([
                ("beep", T("بيب", "Beep")), ("mute", T("سكوت", "Silence"))]), defaultValue: "beep"),
        ]
    ) { inputs, o in
        let ranges = parseRanges(o.string("ranges"))
        guard !ranges.isEmpty else { throw DragError("اكتب الأوقات زي 0:05-0:06", "Enter ranges like 0:05-0:06") }
        let cond = ranges.map { "between(t,\($0.0),\($0.1))" }.joined(separator: "+")
        return try MediaTools.each(inputs, ext: nil, tag: "bleep") { src, dst in
            guard Shell.hasAudio(src) else { throw DragError("الملف ما فيه صوت", "This file has no audio") }
            var graph = "[0:a]volume=enable='\(cond)':volume=0[muted]"
            if o.string("sound") == "beep" {
                graph += ";sine=frequency=1000:sample_rate=48000,volume=0.25,volume=enable='not(\(cond))':volume=0[tone];" +
                         "[muted][tone]amix=inputs=2:duration=first:normalize=0[a]"
            } else {
                graph = graph.replacingOccurrences(of: "[muted]", with: "[a]")
            }
            var args = ["-i", src.path, "-filter_complex", graph, "-map", "[a]"]
            if FileKind.of(src) == .video { args = ["-i", src.path, "-filter_complex", graph, "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k"] }
            else { args += MediaTools.codecArgs(for: dst.pathExtension) }
            try MediaTools.ffmpeg(args + [dst.path])
        }
    }

    static func parseRanges(_ s: String) -> [(Double, Double)] {
        s.split(separator: ",").compactMap { part in
            let p = part.split(separator: "-").map { String($0) }
            guard p.count == 2, let a = parseTime(p[0]), let b = parseTime(p[1]), b > a else { return nil }
            return (a, b)
        }
    }

    // MARK: Audio channels

    static let channels = Tool(
        id: "media.channels", wheel: .tools, ar: "قنوات الصوت", en: "Audio channels", symbol: "headphones",
        accepts: MediaTools.media,
        fields: [OptionField(key: "mode", label: T("شو بدك", "What"), kind: .choice([
            ("mono", T("مونو (نفس الصوت بالسماعتين)", "Mono (same in both ears)")),
            ("left", T("خد اليسار بس (مايك على اليسار)", "Use left only (mic on left)")),
            ("right", T("خد اليمين بس", "Use right only")), ("swap", T("بدّل يمين ويسار", "Swap left/right"))]), defaultValue: "mono")]
    ) { inputs, o in
        let pan: String
        switch o.string("mode") {
        case "left": pan = "pan=stereo|c0=c0|c1=c0"
        case "right": pan = "pan=stereo|c0=c1|c1=c1"
        case "swap": pan = "pan=stereo|c0=c1|c1=c0"
        default: pan = "aformat=channel_layouts=mono"
        }
        return try MediaTools.each(inputs, ext: nil, tag: o.string("mode")) { src, dst in
            guard Shell.hasAudio(src) else { throw DragError("الملف ما فيه صوت", "This file has no audio") }
            if FileKind.of(src) == .video {
                try MediaTools.ffmpeg(["-i", src.path, "-af", pan, "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", dst.path])
            } else {
                try MediaTools.ffmpeg(["-i", src.path, "-af", pan] + MediaTools.codecArgs(for: dst.pathExtension) + [dst.path])
            }
        }
    }
}
