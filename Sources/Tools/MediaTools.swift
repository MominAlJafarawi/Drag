import Foundation

/// Video and audio tools, all through ffmpeg.
enum MediaTools {
    static var all: [Tool] { videoConvert + audioConvert + [compressVideo, trim, gif, normalize, mute] }

    static let media = Accept.allIn([.video, .audio])

    // MARK: Convert wheel

    static let audioFormats: [(ext: String, title: String, args: [String])] = [
        ("mp3", "MP3", ["-c:a", "libmp3lame", "-q:a", "2"]),
        ("m4a", "M4A", ["-c:a", "aac", "-b:a", "192k"]),
        ("wav", "WAV", ["-c:a", "pcm_s16le"]),
        ("flac", "FLAC", ["-c:a", "flac"]),
        ("opus", "Opus", ["-c:a", "libopus", "-b:a", "128k"]),
    ]

    static var videoConvert: [Tool] {
        [
            Tool(id: "vid.to.mp4", wheel: .convert, ar: "MP4", en: "MP4", symbol: "film",
                 accepts: { k, u in k.allSatisfy { $0 == .video } && !u.allSatisfy { $0.pathExtension.lowercased() == "mp4" } }) { inputs, _ in
                try each(inputs, ext: "mp4", tag: nil) { src, dst in try encodeVideo(src, dst, crf: 20, height: nil, hevc: false) }
            },
            Tool(id: "vid.to.mov", wheel: .convert, ar: "MOV", en: "MOV", symbol: "film.stack",
                 accepts: { k, u in k.allSatisfy { $0 == .video } && !u.allSatisfy { $0.pathExtension.lowercased() == "mov" } }) { inputs, _ in
                try each(inputs, ext: "mov", tag: nil) { src, dst in try encodeVideo(src, dst, crf: 20, height: nil, hevc: false) }
            },
            Tool(id: "vid.to.gif", wheel: .convert, ar: "GIF", en: "GIF", symbol: "square.stack.3d.forward.dottedline",
                 accepts: Accept.all(.video)) { inputs, _ in
                try each(inputs, ext: "gif", tag: nil) { src, dst in try makeGIF(src, dst, width: 480, fps: 12, start: nil, end: nil) }
            },
        ]
    }

    static var audioConvert: [Tool] {
        audioFormats.map { f in
            Tool(id: "aud.to.\(f.ext)", wheel: .convert, ar: f.title, en: f.title, symbol: "waveform",
                 accepts: { k, u in
                     k.allSatisfy { $0 == .audio || $0 == .video } && !u.allSatisfy { $0.pathExtension.lowercased() == f.ext }
                 }) { inputs, _ in
                try each(inputs, ext: f.ext, tag: nil) { src, dst in
                    guard Shell.hasAudio(src) else { throw DragError("الملف ما فيه صوت", "This file has no audio") }
                    try ffmpeg(["-i", src.path, "-vn", "-map_metadata", "0"] + f.args + [dst.path])
                }
            }
        }
    }

    // MARK: Tools wheel

    static let compressVideo = Tool(
        id: "vid.compress", wheel: .tools, ar: "ضغط فيديو", en: "Compress", symbol: "arrow.down.right.and.arrow.up.left",
        accepts: Accept.all(.video),
        fields: [
            OptionField(key: "quality", label: T("الجودة", "Quality"), kind: .choice([
                ("23", T("عالية", "High")), ("27", T("متوسطة (مقترح)", "Medium (suggested)")), ("31", T("حجم صغير", "Small file"))]), defaultValue: "27"),
            OptionField(key: "height", label: T("أقصى دقة", "Max resolution"), kind: .choice([
                ("0", T("نفس الأصل", "Original")), ("1080", "1080p"), ("720", "720p")]), defaultValue: "1080"),
            OptionField(key: "codec", label: T("الترميز", "Codec"), kind: .choice([
                ("h264", T("H.264 (بيشتغل بكل مكان)", "H.264 (plays everywhere)")), ("hevc", T("HEVC (أصغر)", "HEVC (smaller)"))]), defaultValue: "h264"),
        ]
    ) { inputs, o in
        var files: [URL] = [], notes: [String] = []
        for src in inputs {
            let tmp = Temp.file("mp4")
            let h = Int(o.number("height"))
            try encodeVideo(src, tmp, crf: Int(o.number("quality", 27)), height: h > 0 ? h : nil, hevc: o.string("codec") == "hevc")
            let before = fileSize(src), after = fileSize(tmp)
            if after >= before {
                try? FileManager.default.removeItem(at: tmp)
                notes.append(T("\(src.lastPathComponent) مضغوط أصلاً، ما في توفير", "\(src.lastPathComponent) is already small"))
                continue
            }
            let dest = Naming.output(for: src, ext: "mp4", tag: "klein")
            try FileManager.default.moveItem(at: tmp, to: dest)
            files.append(dest)
            notes.append("\(formatBytes(before)) → \(formatBytes(after))")
        }
        return ToolResult(files: files, note: notes.joined(separator: "\n"))
    }

    static let trim = Tool(
        id: "media.trim", wheel: .tools, ar: "قص", en: "Trim", symbol: "scissors",
        accepts: media,
        fields: [
            OptionField(key: "start", label: T("من (دقيقة:ثانية)", "From (m:s)"), kind: .text(placeholder: "0:00"), defaultValue: "0:00"),
            OptionField(key: "end", label: T("لحد (فاضي = للآخر)", "To (empty = end)"), kind: .text(placeholder: "0:30"), defaultValue: ""),
        ]
    ) { inputs, o in
        let start = parseTime(o.string("start")) ?? 0
        let end = parseTime(o.string("end"))
        if let end, end <= start { throw DragError("وقت النهاية لازم يكون بعد البداية", "End must be after start") }
        return try each(inputs, ext: nil, tag: "geschnitten") { src, dst in
            var args = ["-ss", String(start), "-i", src.path]
            if let end { args += ["-t", String(end - start)] }
            if FileKind.of(src) == .video {
                args += ["-c:v", "libx264", "-crf", "18", "-preset", "medium", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
            }
            try ffmpeg(args + ["-map_metadata", "0", dst.path])
        }
    }

    static let gif = Tool(
        id: "vid.gif", wheel: .tools, ar: "GIF", en: "GIF", symbol: "square.stack.3d.forward.dottedline",
        accepts: Accept.all(.video),
        fields: [
            OptionField(key: "width", label: T("العرض", "Width"), kind: .number(min: 120, max: 1920, unit: "px"), defaultValue: "480"),
            OptionField(key: "fps", label: T("إطار بالثانية", "Frames/s"), kind: .number(min: 5, max: 30, unit: "fps"), defaultValue: "12"),
            OptionField(key: "start", label: T("من", "From"), kind: .text(placeholder: "0:00"), defaultValue: ""),
            OptionField(key: "end", label: T("لحد", "To"), kind: .text(placeholder: "0:05"), defaultValue: ""),
        ]
    ) { inputs, o in
        try each(inputs, ext: "gif", tag: nil) { src, dst in
            try makeGIF(src, dst, width: Int(o.number("width", 480)), fps: Int(o.number("fps", 12)),
                        start: parseTime(o.string("start")), end: parseTime(o.string("end")))
        }
    }

    static let normalize = Tool(
        id: "media.normalize", wheel: .tools, ar: "توحيد الصوت", en: "Normalize", symbol: "speaker.wave.2",
        accepts: media,
        fields: [OptionField(key: "silence", label: T("شيل السكوت من الأول والآخر", "Trim silent ends"), kind: .toggle, defaultValue: "1")]
    ) { inputs, o in
        try each(inputs, ext: nil, tag: "normalisiert") { src, dst in
            guard Shell.hasAudio(src) else { throw DragError("الملف ما فيه صوت", "This file has no audio") }
            let loud = "loudnorm=I=-16:TP=-1.5:LRA=11"
            if FileKind.of(src) == .video {
                try ffmpeg(["-i", src.path, "-c:v", "copy", "-af", loud, "-c:a", "aac", "-b:a", "192k", dst.path])
            } else {
                let cut = "silenceremove=start_periods=1:start_threshold=-50dB:start_silence=0.1"
                let af = o.flag("silence") ? "\(cut),areverse,\(cut),areverse,\(loud)" : loud
                try ffmpeg(["-i", src.path, "-af", af, "-ar", "48000"] + codecArgs(for: dst.pathExtension) + [dst.path])
            }
        }
    }

    static let mute = Tool(
        id: "vid.mute", wheel: .tools, ar: "كتم الصوت", en: "Mute", symbol: "speaker.slash",
        accepts: Accept.all(.video)
    ) { inputs, _ in
        try each(inputs, ext: nil, tag: "ohne-Ton") { src, dst in
            try ffmpeg(["-i", src.path, "-c:v", "copy", "-an", dst.path])
        }
    }

    // MARK: Helpers

    /// Runs `body` for each file into a fresh output name. ext nil = same extension.
    static func each(_ inputs: [URL], ext: String?, tag: String?, _ body: (URL, URL) throws -> Void) throws -> ToolResult {
        var out: [URL] = []
        for src in inputs {
            let dest = Naming.output(for: src, ext: ext ?? src.pathExtension.lowercased(), tag: tag)
            do { try body(src, dest) } catch {
                try? FileManager.default.removeItem(at: dest)
                Naming.release(dest)
                throw error
            }
            out.append(dest)
        }
        return ToolResult(files: out)
    }

    static func ffmpeg(_ args: [String]) throws {
        try Shell.run("ffmpeg", ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"] + args)
    }

    static func codecArgs(for ext: String) -> [String] {
        audioFormats.first { $0.ext == ext.lowercased() }?.args ?? ["-c:a", "aac", "-b:a", "192k"]
    }

    static func encodeVideo(_ src: URL, _ dst: URL, crf: Int, height: Int?, hevc: Bool) throws {
        var args = ["-i", src.path, "-map", "0:v:0", "-map", "0:a?", "-map_metadata", "0"]
        if let height { args += ["-vf", "scale=-2:'min(\(height),ih)'"] }
        args += hevc ? ["-c:v", "libx265", "-crf", String(crf + 2), "-preset", "medium", "-tag:v", "hvc1"]
                     : ["-c:v", "libx264", "-crf", String(crf), "-preset", "medium"]
        args += ["-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart", dst.path]
        try ffmpeg(args)
    }

    static func makeGIF(_ src: URL, _ dst: URL, width: Int, fps: Int, start: Double?, end: Double?) throws {
        var args: [String] = []
        if let start { args += ["-ss", String(start)] }
        args += ["-i", src.path]
        if let end { args += ["-t", String(end - (start ?? 0))] }
        let vf = "fps=\(fps),scale=\(width):-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4"
        try ffmpeg(args + ["-vf", vf, "-loop", "0", dst.path])
    }
}
