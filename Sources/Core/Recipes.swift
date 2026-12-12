import Foundation

struct RecipeStep: Codable, Identifiable, Equatable {
    var id = UUID()
    var tool: String
    var options: [String: String] = [:]

    init(tool: String, options: [String: String] = [:]) { self.tool = tool; self.options = options }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        tool = try c.decodeIfPresent(String.self, forKey: .tool) ?? ""
        options = try c.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }
}

/// A saved chain of tools: one drop runs all steps, only the last result is kept.
struct Recipe: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var steps: [RecipeStep]
    /// Empty = next to the original file.
    var folder: String = ""

    init(name: String, steps: [RecipeStep], folder: String = "") { self.name = name; self.steps = steps; self.folder = folder }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Recipe"
        steps = try c.decodeIfPresent([RecipeStep].self, forKey: .steps) ?? []
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
    }
}

/// Stores recipes in Application Support/Drag/recipes.json.
/// A file that exists but cannot be read is moved aside, never overwritten.
final class Recipes: ObservableObject {
    static let shared = Recipes()
    @Published var list: [Recipe] = [] { didSet { if loaded { save() } } }
    private var loaded = false

    static var dataDir: URL {
        if let custom = ProcessInfo.processInfo.environment["DRAG_DATA"] { return URL(fileURLWithPath: custom) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Drag")
    }
    static var fileURL: URL { dataDir.appendingPathComponent("recipes.json") }

    init() { load() }

    func load() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.dataDir, withIntermediateDirectories: true)
        loaded = false
        if let data = try? Data(contentsOf: Self.fileURL) {
            if let decoded = try? JSONDecoder().decode([Recipe].self, from: data) {
                list = decoded
                backupDaily(data)
            } else {
                let aside = Self.dataDir.appendingPathComponent("recipes.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? fm.moveItem(at: Self.fileURL, to: aside)
                Log.write("recipes unreadable, moved to \(aside.lastPathComponent)")
                list = Self.starters
            }
        } else {
            list = Self.starters
        }
        loaded = true
        if !fm.fileExists(atPath: Self.fileURL.path) { save() }
    }

    private func save() {
        guard let data = try? JSONEncoder.pretty.encode(list) else { return }
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    /// One copy per day, the last 7 kept.
    private func backupDaily(_ data: Data) {
        let dir = Self.dataDir.appendingPathComponent("Backups")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("recipes-\(Naming.today()).json")
        if !FileManager.default.fileExists(atPath: file.path) { try? data.write(to: file) }
        let old = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("recipes-") }.sorted()
        for name in old.dropLast(7) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
    }

    static let starters: [Recipe] = [
        Recipe(name: "منتج للسوشيال", steps: [
            RecipeStep(tool: "img.removebg", options: ["crop": "1"]),
            RecipeStep(tool: "img.frame", options: ["size": "all", "fit": "fit", "bg": "white", "pad": "10"]),
        ]),
        Recipe(name: "صور للموقع", steps: [
            RecipeStep(tool: "img.resize", options: ["mode": "long", "value": "1600"]),
            RecipeStep(tool: "img.compress", options: ["kb": "250", "format": "webp"]),
        ]),
    ]

    /// Tools a recipe step may use: everything that works without a window.
    static var stepTools: [Tool] {
        Registry.base.filter { !$0.onMain && $0.id != "vis.qr" && $0.wheel != .actions }
    }

    // MARK: As wheel tools

    static var tools: [Tool] {
        shared.list.compactMap { recipe in
            guard let first = recipe.steps.first.flatMap({ Registry.toolWithoutRecipes($0.tool) }) else { return nil }
            return Tool(id: "recipe.\(recipe.id.uuidString)", wheel: .tools, ar: recipe.name, en: recipe.name,
                        symbol: "wand.and.stars", accepts: first.accepts) { inputs, _ in try run(recipe, inputs) }
        }
    }

    static func run(_ recipe: Recipe, _ inputs: [URL]) throws -> ToolResult {
        guard !recipe.steps.isEmpty else { throw DragError("الوصفة فاضية", "The recipe has no steps") }
        let work = Temp.dir.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let folder = recipe.folder.isEmpty ? nil : URL(fileURLWithPath: (recipe.folder as NSString).expandingTildeInPath)
        let ctx = RecipeContext(tag: Naming.clean(recipe.name), folder: folder)
        RecipeContext.current = ctx
        defer {
            RecipeContext.current = nil
            try? FileManager.default.removeItem(at: work)
        }
        var current = inputs
        var notes: [String] = []
        for (i, step) in recipe.steps.enumerated() {
            guard let tool = Registry.toolWithoutRecipes(step.tool) else {
                throw DragError("خطوة \(i + 1): الأداة مش موجودة", "Step \(i + 1): tool not found")
            }
            let kinds = current.map(FileKind.of)
            guard tool.accepts(kinds, current) else {
                throw DragError("خطوة \(i + 1) (\(tool.title)) ما بتقبل هالملفات", "Step \(i + 1) (\(tool.title)) cannot take these files")
            }
            ctx.tempDir = i == recipe.steps.count - 1 ? nil : work
            var values = Dictionary(uniqueKeysWithValues: tool.fields.map { ($0.key, $0.defaultValue) })
            values.merge(step.options) { $1 }
            let r = try tool.run(current, Options(values: values))
            if let n = r.note { notes.append(n) }
            if !r.files.isEmpty { current = r.files }
            if i == recipe.steps.count - 1 && r.files.isEmpty {
                // The last step made nothing new (e.g. already small): keep the last work result under a proper name.
                current = try current.map { src in
                    let dest = Naming.output(for: src, ext: src.pathExtension)
                    try FileManager.default.copyItem(at: src, to: dest)
                    return dest
                }
            }
        }
        return ToolResult(files: current, note: notes.last)
    }
}

extension Registry {
    /// Lookup that does not build recipe tools (avoids recursion).
    static func toolWithoutRecipes(_ id: String) -> Tool? {
        base.first { $0.id == id }
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
