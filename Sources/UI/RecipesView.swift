import SwiftUI
import AppKit

/// Settings tab: make and edit recipes (chains of tools).
struct RecipesView: View {
    @ObservedObject var store = Recipes.shared
    @State private var selection: UUID?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                List(selection: $selection) {
                    ForEach(store.list) { r in
                        Label(r.name, systemImage: "wand.and.stars").tag(r.id)
                    }
                }
                .frame(width: 180)
                HStack {
                    Button { add() } label: { Image(systemName: "plus") }.help(T("وصفة جديدة", "New recipe"))
                    Button { remove() } label: { Image(systemName: "minus") }
                        .disabled(selection == nil).help(T("احذف الوصفة", "Delete recipe"))
                }
            }
            if let i = store.list.firstIndex(where: { $0.id == selection }) {
                RecipeDetail(recipe: $store.list[i])
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(T("الوصفة = كذا أداة بسحبة وحدة.", "A recipe = several tools in one drop."))
                        .font(.system(size: 16, weight: .semibold))
                    Text(T("اختار وصفة أو اعمل وحدة جديدة بـ +. بتطلع بعجلة الأدوات (Cmd).",
                           "Pick a recipe or add one with +. It shows in the Tools wheel (Cmd)."))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { if selection == nil { selection = store.list.first?.id } }
    }

    private func add() {
        let r = Recipe(name: T("وصفة جديدة", "New recipe"), steps: [])
        store.list.append(r)
        selection = r.id
    }

    private func remove() {
        guard let id = selection, let r = store.list.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = T("أحذف الوصفة «\(r.name)»؟", "Delete the recipe \"\(r.name)\"?")
        alert.informativeText = T("الملفات اللي عملتها ما بتنحذف.", "Files it made are kept.")
        alert.addButton(withTitle: T("احذف", "Delete"))
        alert.addButton(withTitle: T("إلغاء", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.list.removeAll { $0.id == id }
        selection = store.list.first?.id
    }
}

struct RecipeDetail: View {
    @Binding var recipe: Recipe
    @State private var expanded: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField(T("اسم الوصفة", "Recipe name"), text: $recipe.name)
                    .textFieldStyle(.roundedBorder).font(.system(size: 16, weight: .semibold))

                HStack {
                    Text(T("تنحفظ:", "Save to:"))
                    Text(recipe.folder.isEmpty ? T("جنب الملف الأصلي", "Next to the original") : (recipe.folder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Spacer()
                    Button(T("اختار مجلد…", "Folder…")) { pickFolder() }
                    if !recipe.folder.isEmpty { Button(T("جنب الأصل", "Beside")) { recipe.folder = "" } }
                }

                Text(T("الخطوات", "Steps")).font(.system(size: 14, weight: .bold)).padding(.top, 4)
                if recipe.steps.isEmpty {
                    Text(T("ما في خطوات. زيد أول خطوة من تحت.", "No steps yet. Add one below.")).foregroundStyle(.secondary)
                }
                ForEach(Array(recipe.steps.enumerated()), id: \.element.id) { i, step in
                    stepRow(i, step)
                }

                Menu(T("زيد خطوة", "Add step")) {
                    ForEach(Recipes.stepTools, id: \.id) { t in
                        Button(t.title + " · " + t.wheel.title) {
                            let s = RecipeStep(tool: t.id, options: Dictionary(uniqueKeysWithValues: t.fields.map { ($0.key, $0.defaultValue) }))
                            recipe.steps.append(s)
                            expanded = s.id
                        }
                    }
                }.frame(width: 160)
            }.padding(.trailing, 6)
        }
    }

    @ViewBuilder private func stepRow(_ i: Int, _ step: RecipeStep) -> some View {
        let tool = Registry.toolWithoutRecipes(step.tool)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(i + 1)").font(.system(size: 13, weight: .bold)).frame(width: 22, height: 22)
                    .background(Circle().fill(Theme.accent.opacity(0.25)))
                Image(systemName: tool?.symbol ?? "questionmark")
                Text(tool?.title ?? step.tool).font(.system(size: 14, weight: .semibold))
                Spacer()
                if !(tool?.fields.isEmpty ?? true) {
                    Button { expanded = expanded == step.id ? nil : step.id } label: {
                        Image(systemName: expanded == step.id ? "chevron.up" : "slider.horizontal.3")
                    }.buttonStyle(.borderless).help(T("الخيارات", "Options"))
                }
                Button { move(i, -1) } label: { Image(systemName: "arrow.up") }.buttonStyle(.borderless).disabled(i == 0)
                Button { move(i, 1) } label: { Image(systemName: "arrow.down") }.buttonStyle(.borderless)
                    .disabled(i == recipe.steps.count - 1)
                Button { recipe.steps.remove(at: i) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    .help(T("شيل الخطوة", "Remove step"))
            }
            if expanded == step.id, let tool {
                ForEach(tool.fields, id: \.key) { f in
                    FieldRow(field: f, value: Binding(
                        get: { recipe.steps[safe: i]?.options[f.key] ?? f.defaultValue },
                        set: { v in if recipe.steps.indices.contains(i) { recipe.steps[i].options[f.key] = v } }))
                }.padding(.leading, 30)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    private func move(_ i: Int, _ d: Int) {
        let j = i + d
        guard recipe.steps.indices.contains(j) else { return }
        recipe.steps.swapAt(i, j)
    }

    private func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { recipe.folder = u.path }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
