import AppKit

/// One field in a tool's small options form.
struct OptionField {
    enum Kind {
        case number(min: Double, max: Double, unit: String)
        case choice([(value: String, label: String)])
        case text(placeholder: String)
        case toggle
        case file
    }
    let key: String
    let label: String
    let kind: Kind
    let defaultValue: String
}

struct Options {
    var values: [String: String]
    func string(_ k: String) -> String { values[k] ?? "" }
    func number(_ k: String, _ fallback: Double = 0) -> Double {
        Double(string(k).replacingOccurrences(of: ",", with: ".")) ?? fallback
    }
    func flag(_ k: String) -> Bool { string(k) == "1" }
}

/// What a tool returns: files made, and/or a short message.
struct ToolResult {
    var files: [URL] = []
    var note: String? = nil
}

struct Tool {
    let id: String
    let wheel: Wheel
    let ar: String
    let en: String
    let symbol: String
    /// Can this tool take these files?
    let accepts: (_ kinds: [FileKind], _ urls: [URL]) -> Bool
    var fields: [OptionField] = []
    /// true = the tool must run on the main thread (UI actions).
    var onMain = false
    let run: (_ inputs: [URL], _ options: Options) throws -> ToolResult

    var title: String { T(ar, en) }
    func defaults() -> [String: String] {
        var d = Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0.defaultValue) })
        for (k, v) in Settings.shared.lastOptions(id) where d[k] != nil { d[k] = v }
        return d
    }
}

/// Helpers for `accepts`.
enum Accept {
    static func all(_ kind: FileKind, min: Int = 1) -> (_ k: [FileKind], _ u: [URL]) -> Bool {
        { k, _ in k.count >= min && k.allSatisfy { $0 == kind } }
    }
    static func allIn(_ kinds: Set<FileKind>) -> (_ k: [FileKind], _ u: [URL]) -> Bool {
        { k, _ in !k.isEmpty && k.allSatisfy { kinds.contains($0) } }
    }
    static let anything: (_ k: [FileKind], _ u: [URL]) -> Bool = { k, _ in !k.isEmpty }
    /// Images that are not already in format `ext`.
    static func images(notExt exts: Set<String>) -> (_ k: [FileKind], _ u: [URL]) -> Bool {
        { k, u in k.allSatisfy { $0 == .image } && !u.allSatisfy { exts.contains($0.pathExtension.lowercased()) } }
    }
}

enum Registry {
    /// Every tool except recipes (recipes are built from these).
    static var base: [Tool] {
        ImageTools.all + EditTools.all + VisionTools.all + MediaTools.all + VideoTools.all + SubtitleTools.all
            + PDFTools.all + PDFTools2.all + OfficeTools.all + FileTools.all + ActionTools.all
    }
    static var all: [Tool] { base + Recipes.tools }

    static func tools(for wheel: Wheel, urls: [URL]) -> [Tool] {
        let kinds = urls.map(FileKind.of)
        return all.filter { $0.wheel == wheel && $0.accepts(kinds, urls) }
    }
    static func tool(_ id: String) -> Tool? { all.first { $0.id == id } }
}
