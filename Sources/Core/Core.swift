import AppKit
import UniformTypeIdentifiers

enum FileKind: String {
    case image, video, audio, pdf, folder, document, presentation, spreadsheet, ebook, archive, other

    static let documentExts: Set<String> = ["docx", "doc", "rtf", "rtfd", "odt", "txt", "md", "markdown", "html", "htm", "pages", "srt"]
    static let presentationExts: Set<String> = ["pptx", "ppt", "key", "odp"]
    static let spreadsheetExts: Set<String> = ["xlsx", "xls", "numbers", "ods", "csv"]
    static let archiveExts: Set<String> = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "xz", "tbz", "txz"]

    static func of(_ url: URL) -> FileKind {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey])
        let ext = url.pathExtension.lowercased()
        // Bundles like .pages/.key/.numbers/.rtfd are folders on disk but documents to the user.
        if documentExts.contains(ext) { return .document }
        if presentationExts.contains(ext) { return .presentation }
        if spreadsheetExts.contains(ext) { return .spreadsheet }
        if ext == "epub" { return .ebook }
        if archiveExts.contains(ext) { return .archive }
        if values?.isDirectory == true { return .folder }
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        return .other
    }
}

/// Runs command line tools (ffmpeg, cwebp...). Arguments are passed as a list, never through a shell.
enum Shell {
    static let searchDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

    static func find(_ name: String) -> String? {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/\(name)").path,
           FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        return searchDirs.map { "\($0)/\(name)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    static func run(_ name: String, _ args: [String], in cwd: URL? = nil) throws -> String {
        guard let exe = find(name) else {
            throw DragError("الأداة \(name) مش موجودة. ركّبها بـ: brew install \(name == "cwebp" ? "webp" : name)",
                            "\(name) is missing. Install it with: brew install \(name == "cwebp" ? "webp" : name)")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        try p.run()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let tail = String(decoding: errData, as: UTF8.self).split(separator: "\n").suffix(3).joined(separator: " ")
            Log.write("\(name) failed: \(tail.prefix(300))")
            throw DragError("فشلت العملية (\(name)): \(tail.prefix(160))", "\(name) failed: \(tail.prefix(160))")
        }
        return String(decoding: outData, as: UTF8.self)
    }

    /// Media length in seconds (0 when unknown).
    static func duration(_ url: URL) -> Double {
        let out = (try? run("ffprobe", ["-v", "error", "-show_entries", "format=duration",
                                         "-of", "default=nw=1:nk=1", url.path])) ?? ""
        return Double(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    static func hasAudio(_ url: URL) -> Bool {
        let out = (try? run("ffprobe", ["-v", "error", "-select_streams", "a", "-show_entries",
                                         "stream=index", "-of", "csv=p=0", url.path])) ?? ""
        return !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Temporary work files live in one folder that is emptied at start.
enum Temp {
    static let dir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("Drag-work", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static func file(_ ext: String) -> URL { dir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext) }
    static func clean() {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
    }
}

/// Parses "1:30", "90", "1:02:03.5" into seconds.
func parseTime(_ s: String) -> Double? {
    let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    if t.isEmpty { return nil }
    var total = 0.0
    for part in t.split(separator: ":") {
        guard let v = Double(part) else { return nil }
        total = total * 60 + v
    }
    return total
}

func formatBytes(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}

func fileSize(_ url: URL) -> Int {
    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
}
