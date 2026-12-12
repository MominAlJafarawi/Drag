import AppKit
import PDFKit

/// Phase 3 checks: subtitles, video edits, bleep, channels, PDF split / PDF/A / organiser.
extension SelfTest {
    static var speech: URL { dir.appendingPathComponent("Fixtures/speech-de.m4a") }

    static func makeSpeech() throws {
        let aiff = Temp.file("aiff")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", "Anna", "-o", aiff.path, "Guten Tag. Wir installieren heute eine Photovoltaikanlage in Hannover."]
        try p.run(); p.waitUntilExit()
        defer { try? FileManager.default.removeItem(at: aiff) }
        try MediaTools.ffmpeg(["-i", aiff.path, "-c:a", "aac", speech.path])
    }

    static func audioChannels(_ url: URL) -> String {
        ((try? Shell.run("ffprobe", ["-v", "error", "-select_streams", "a:0", "-show_entries", "stream=channels", "-of", "csv=p=0", url.path])) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Loudest level (dB) between two times.
    static func maxVolume(_ url: URL, from a: Double, to b: Double) -> Double {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Shell.find("ffmpeg")!)
        p.arguments = ["-hide_banner", "-ss", String(a), "-t", String(b - a), "-i", url.path, "-af", "volumedetect", "-f", "null", "-"]
        let err = Pipe(); p.standardError = err; p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        let s = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let r = s.range(of: #"max_volume: (-?[\d.]+|-inf) dB"#, options: .regularExpression) else { return 0 }
        let v = s[r].replacingOccurrences(of: "max_volume: ", with: "").replacingOccurrences(of: " dB", with: "")
        return v == "-inf" ? -200 : Double(v) ?? 0
    }

    static func frame(_ video: URL, at t: Double) throws -> CGImage {
        let png = Temp.file("png")
        try MediaTools.ffmpeg(["-ss", String(t), "-i", video.path, "-frames:v", "1", png.path])
        defer { try? FileManager.default.removeItem(at: png) }
        return try ImageKit.load(png)
    }

    static func registerPhase3() {
        test("SRT read/write round trip") {
            let cues = [SRT.Cue(start: 0, end: 1.5, text: "مرحبا"), SRT.Cue(start: 61.25, end: 3725.004, text: "Zwei\nZeilen")]
            let f = Temp.file("srt")
            try SRT.write(cues, to: f)
            let back = SRT.parse(try String(contentsOf: f, encoding: .utf8))
            return back.count == 2 && back[0].text == "مرحبا" && abs(back[1].end - 3725.004) < 0.002 && back[1].text == "Zwei\nZeilen" ? nil : "\(back)"
        }
        test("speech → SRT (Whisper, German)") {
            guard SubtitleTools.modelPath != nil else { return "model missing" }
            try makeSpeech()
            let f = try runTool("sub.srt", [speech], ["lang": "auto", "short": "1"]).files[0]
            let text = try String(contentsOf: f, encoding: .utf8)
            return text.contains("Hannover") && SRT.parse(text).count >= 1 ? nil : "got: \(text.prefix(120))"
        }
        test("burn subtitles into video") {
            let srt = dir.appendingPathComponent("Fixtures/clip.srt")
            try SRT.write([SRT.Cue(start: 0.5, end: 3.5, text: "تجربة الترجمة Test")], to: srt)
            let r = try runTool("sub.burn", [video, srt], ["style": "box", "pos": "middle", "size": "l"])
            let out = r.files[0]
            guard abs(Shell.duration(out) - 4) < 0.3 else { return "duration \(Shell.duration(out))" }
            let a = try frame(video, at: 2), b = try frame(out, at: 2)
            // The caption box sits 22% up from the bottom, centred.
            let pa = pixel(a, a.width / 2, Int(Double(a.height) * 0.22) + 8), pb = pixel(b, b.width / 2, Int(Double(b.height) * 0.22) + 8)
            let diff = abs(Int(pa[0]) - Int(pb[0])) + abs(Int(pa[1]) - Int(pb[1])) + abs(Int(pa[2]) - Int(pb[2]))
            return diff > 60 ? nil : "caption not visible (\(pa) vs \(pb))"
        }
        test("burn subtitles hidden outside their time") {
            let out = try runTool("sub.burn", [video, dir.appendingPathComponent("Fixtures/clip.srt")], ["style": "box", "pos": "middle"]).files[0]
            let a = try frame(video, at: 0.1), b = try frame(out, at: 0.1)
            let pa = pixel(a, a.width / 2, Int(Double(a.height) * 0.22) + 8), pb = pixel(b, b.width / 2, Int(Double(b.height) * 0.22) + 8)
            let diff = abs(Int(pa[0]) - Int(pb[0])) + abs(Int(pa[1]) - Int(pb[1])) + abs(Int(pa[2]) - Int(pb[2]))
            return diff < 60 ? nil : "caption shown too early"
        }
        test("reel format 9:16 with blurred background") {
            let f = try runTool("vid.reframe", [video], ["ratio": "9:16", "fit": "blur"]).files[0]
            return probe(f, "stream=width,height") == "1080,1920" ? nil : probe(f, "stream=width,height")
        }
        test("post format 1:1 by cropping") {
            let f = try runTool("vid.reframe", [video], ["ratio": "1:1", "fit": "crop"]).files[0]
            return probe(f, "stream=width,height") == "1080,1080" ? nil : probe(f, "stream=width,height")
        }
        test("speed 2×") {
            let f = try runTool("vid.speed", [video], ["factor": "2"]).files[0]
            return abs(Shell.duration(f) - 2) < 0.25 && Shell.hasAudio(f) ? nil : "duration \(Shell.duration(f))"
        }
        test("speed chain for 4× audio") { VideoTools.atempo(4) == "atempo=2,atempo=2.0" ? nil : VideoTools.atempo(4) }
        test("split every 1 s → 4 parts") {
            let r = try runTool("vid.split", [video], ["mode": "every", "every": "1"])
            return r.files.count == 4 && r.files.allSatisfy({ abs(Shell.duration($0) - 1) < 0.25 }) ? nil : "parts \(r.files.count)"
        }
        test("split at 0:01.5 → 2 parts") {
            let r = try runTool("vid.split", [tone], ["mode": "at", "at": "0:01.5"])
            return r.files.count == 2 && abs(Shell.duration(r.files[0]) - 1.5) < 0.1 ? nil : "parts \(r.files.count)"
        }
        test("6 frames go in a folder") {
            let r = try runTool("vid.frames", [video], ["count": "6", "format": "jpg"])
            return r.files.count == 6 && r.files[0].deletingLastPathComponent().lastPathComponent.contains("Frames") ? nil : "\(r.files.count)"
        }
        test("bleep: range goes silent (mute mode)") {
            let f = try runTool("media.bleep", [tone], ["ranges": "0:01.2-0:01.8", "sound": "mute"]).files[0]
            let inside = maxVolume(f, from: 1.3, to: 1.7), outside = maxVolume(f, from: 2.1, to: 2.6)
            return inside < -60 && outside > -30 ? nil : "inside \(inside) dB, outside \(outside) dB"
        }
        test("bleep: beep tone on video keeps picture") {
            let f = try runTool("media.bleep", [video], ["ranges": "1-2", "sound": "beep"]).files[0]
            return probe(f, "stream=width") == "1280" && abs(Shell.duration(f) - 4) < 0.3 ? nil : "streams"
        }
        test("bleep: bad ranges → clear message") {
            do { _ = try runTool("media.bleep", [tone], ["ranges": "abc"]); return "accepted" } catch { return nil }
        }
        test("audio channels → mono") {
            let f = try runTool("media.channels", [video], ["mode": "mono"]).files[0]
            return audioChannels(f) == "1" ? nil : "channels \(audioChannels(f))"
        }
        test("split PDF: every page") {
            let r = try runTool("pdf.split", [pdf2], ["mode": "each"])
            return r.files.count == 2 && r.files.allSatisfy { PDFDocument(url: $0)?.pageCount == 1 } ? nil : "\(r.files.count)"
        }
        test("split PDF: ranges 1-3, 4-6") {
            let r = try runTool("pdf.split", [pdf6], ["mode": "ranges", "ranges": "1-3, 4-6"])
            return r.files.count == 2 && r.files.allSatisfy { PDFDocument(url: $0)?.pageCount == 3 } ? nil : "\(r.files.count)"
        }
        test("page ranges parser ignores bad parts") {
            PDFTools2.parsePageRanges("2-1, 0, 3, 5-99", count: 6) == [[2], [4, 5]] ? nil : "\(PDFTools2.parsePageRanges("2-1, 0, 3, 5-99", count: 6))"
        }
        test("PDF/A-2b") {
            let f = try runTool("pdf.pdfa", [pdf2]).files[0]
            return PDFTools2.isPDFA(f) && PDFDocument(url: f)?.pageCount == 2 ? nil : "not PDF/A"
        }
        test("organizer: rotate, remove, reorder, save") {
            let m = try PDFOrganizerModel(pdf6)
            m.selected = [m.pages[0].id]; m.rotateSelected()
            m.selected = [m.pages[1].id]; m.deleteSelected()
            m.move(m.pages[4].id, before: m.pages[0].id)
            let f = try m.save()
            guard let d = PDFDocument(url: f), d.pageCount == 5 else { return "pages" }
            return d.page(at: 1)?.rotation == 90 && d.page(at: 0)?.string?.contains("Seite 6") != false ? nil : "order/rotation"
        }
    }
}
