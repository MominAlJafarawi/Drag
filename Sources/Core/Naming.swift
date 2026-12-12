import Foundation

/// Output names and places. Never overwrites: a taken name gets the next version (v02, v03...).
enum Naming {
    private static let lock = NSLock()
    private static var reserved = Set<String>()
    private static let guidePattern = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2})_(.+)_v(\d{2,})$"#)

    /// Folder where results of `source` go.
    static func folder(for source: URL) -> URL {
        let fm = FileManager.default
        let desktop = fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        if Settings.shared.outputPlace == "desktop" { return desktop }
        let dir = source.deletingLastPathComponent()
        return fm.isWritableFile(atPath: dir.path) ? dir : desktop
    }

    /// Company name when the file sits in "01 العمل/<Company>/...".
    static func entity(for source: URL) -> String {
        let parts = source.pathComponents
        if let i = parts.firstIndex(of: "01 العمل"), i + 1 < parts.count {
            let company = parts[i + 1]
            if !company.hasPrefix("_") && !company.hasPrefix(".") && company != source.lastPathComponent {
                return clean(company)
            }
        }
        return clean(Settings.shared.defaultEntity)
    }

    /// Turns a name into a safe topic: no spaces, no "final" or "(1)", no underscores.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\(\d+\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)[-_ ]?(final|copy|kopie|نهائي)\b"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[\s_/:]+"#, with: "-", options: .regularExpression)
        t = t.replacingOccurrences(of: #"-{2,}"#, with: "-", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "-. "))
    }

    static func today() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// Main entry: a free output URL for `source` with extension `ext`.
    /// `tag` says what was done (e.g. "Story"); `part` numbers multi-file results.
    static func output(for source: URL, ext: String, tag: String? = nil, part: Int? = nil, in folder: URL? = nil) -> URL {
        if let ctx = RecipeContext.current {
            if let temp = ctx.tempDir {
                // Middle step of a recipe: a work file that remembers the original and what was done.
                let name = UUID().uuidString.prefix(8) + (part.map { String(format: "_p%02d", $0) } ?? "")
                let url = temp.appendingPathComponent("\(name).\(ext)")
                let o = ctx.origin(of: source)
                ctx.origins[url.path] = (o.url, o.tags + [tag].compactMap { $0 })
                return url
            }
            // Last step: name it after the original file, in the recipe's folder.
            let o = ctx.origin(of: source)
            let tags = ([ctx.tag] + o.tags + [tag].compactMap { $0 }).filter { !$0.isEmpty }
            let target = ctx.folder ?? folder ?? self.folder(for: o.url)
            try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            RecipeContext.current = nil
            defer { RecipeContext.current = ctx }
            return output(for: o.url, ext: ext, tag: tags.isEmpty ? nil : tags.joined(separator: "-"), part: part, in: target)
        }
        let dir = folder ?? self.folder(for: source)
        let stem = source.deletingPathExtension().lastPathComponent
        let partSuffix = part.map { String(format: "_p%02d", $0) } ?? ""
        lock.lock(); defer { lock.unlock() }

        if Settings.shared.namingMode == "simple" {
            let base = stem + (tag.map { "-\($0)" } ?? "") + partSuffix
            var n = 1
            while true {
                let name = n == 1 ? "\(base).\(ext)" : "\(base)-\(n).\(ext)"
                let url = dir.appendingPathComponent(name)
                if isFree(url) { return reserve(url) }
                n += 1
            }
        }

        var base: String
        var version = 1
        let range = NSRange(stem.startIndex..., in: stem)
        if let m = guidePattern.firstMatch(in: stem, range: range),
           let r = Range(m.range(at: 3), in: stem), let v = Int(stem[r]),
           let all = Range(NSRange(location: 0, length: m.range(at: 3).location - 2), in: stem) {
            // Already named by the guide: keep the name, raise the version when needed.
            base = String(stem[all])
            version = v
            if let tag { base += "-\(tag)" }
        } else {
            let entity = entity(for: source)
            var topic = clean(stem)
            if let tag { topic += "-\(tag)" }
            base = [today(), entity, topic].filter { !$0.isEmpty }.joined(separator: "_")
        }
        while true {
            let url = dir.appendingPathComponent(String(format: "%@_v%02d%@.%@", base, version, partSuffix, ext))
            if isFree(url) { return reserve(url) }
            version += 1
        }
    }

    /// A free folder for many results (5 or more files get their own folder).
    static func folderForMany(source: URL, tag: String) -> URL {
        let probe = output(for: source, ext: "dir", tag: tag)
        release(probe)
        let dir = probe.deletingPathExtension()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func isFree(_ url: URL) -> Bool {
        !FileManager.default.fileExists(atPath: url.path) && !reserved.contains(url.path)
    }
    private static func reserve(_ url: URL) -> URL { reserved.insert(url.path); return url }
    static func release(_ url: URL) { lock.lock(); reserved.remove(url.path); lock.unlock() }
}

/// Naming state while a recipe runs on this thread.
final class RecipeContext {
    var tempDir: URL?
    var origins: [String: (url: URL, tags: [String])] = [:]
    let tag: String
    let folder: URL?

    init(tag: String, folder: URL?) { self.tag = tag; self.folder = folder }

    func origin(of url: URL) -> (url: URL, tags: [String]) { origins[url.path] ?? (url, []) }

    static var current: RecipeContext? {
        get { Thread.current.threadDictionary["drag.recipe"] as? RecipeContext }
        set { Thread.current.threadDictionary["drag.recipe"] = newValue }
    }
}
