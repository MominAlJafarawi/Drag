import AppKit
import PDFKit
import SwiftUI

/// PDF: split, PDF/A for archiving, and a page organiser window.
enum PDFTools2 {
    static var all: [Tool] { [split, pdfA, organize] }

    // MARK: Split

    static let split = Tool(
        id: "pdf.split", wheel: .tools, ar: "قسّم PDF", en: "Split PDF", symbol: "doc.on.doc.fill",
        accepts: { k, _ in k == [.pdf] },
        fields: [
            OptionField(key: "mode", label: T("قسّم", "Split"), kind: .choice([
                ("each", T("كل صفحة لحال", "Every page")), ("ranges", T("مجموعات (مثلاً 1-3, 4-6)", "Ranges (e.g. 1-3, 4-6)"))]), defaultValue: "each"),
            OptionField(key: "ranges", label: T("المجموعات", "Ranges"), kind: .text(placeholder: "1-3, 4, 5-8"), defaultValue: ""),
        ]
    ) { inputs, o in
        let src = inputs[0]
        let doc = try PDFTools.open(src)
        let n = doc.pageCount
        var groups: [[Int]]
        if o.string("mode") == "ranges" {
            groups = parsePageRanges(o.string("ranges"), count: n)
            guard !groups.isEmpty else { throw DragError("اكتب صفحات صح، مثلاً 1-3, 4", "Enter valid pages, e.g. 1-3, 4") }
        } else {
            groups = (0..<n).map { [$0] }
        }
        let folder = groups.count >= 5 ? Naming.folderForMany(source: src, tag: "Seiten") : nil
        var out: [URL] = []
        for (i, g) in groups.enumerated() {
            let part = PDFDocument()
            for p in g { if let page = doc.page(at: p)?.copy() as? PDFPage { part.insert(page, at: part.pageCount) } }
            let dest = Naming.output(for: src, ext: "pdf", part: i + 1, in: folder)
            guard part.write(to: dest) else { throw DragError("فشل حفظ جزء \(i + 1)", "Saving part \(i + 1) failed") }
            out.append(dest)
        }
        return ToolResult(files: out, note: T("\(out.count) ملفات", "\(out.count) files"))
    }

    /// "1-3, 5" → [[0,1,2],[4]] (zero-based, inside the page count).
    static func parsePageRanges(_ s: String, count: Int) -> [[Int]] {
        s.split(separator: ",").compactMap { part in
            let p = part.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let a = p.first, a >= 1, a <= count else { return nil }
            let b = min(p.count > 1 ? p[1] : a, count)
            guard b >= a else { return nil }
            return Array((a - 1)...(b - 1))
        }
    }

    // MARK: PDF/A (Ghostscript)

    static let pdfA = Tool(
        id: "pdf.pdfa", wheel: .convert, ar: "PDF/A أرشيف", en: "PDF/A archive", symbol: "archivebox",
        accepts: Accept.all(.pdf)
    ) { inputs, _ in
        guard let gs = Shell.find("gs") else {
            throw DragError("Ghostscript مش موجود. ركّبه بـ: brew install ghostscript", "Ghostscript missing: brew install ghostscript")
        }
        let share = URL(fileURLWithPath: gs).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("share/ghostscript")
        guard let icc = findFile(in: share, named: "srgb.icc") else { throw DragError("ملف الألوان sRGB مش موجود", "sRGB profile missing") }
        var out: [URL] = []
        for src in inputs {
            let def = Temp.file("ps")
            defer { try? FileManager.default.removeItem(at: def) }
            try pdfaDefinition(icc: icc, title: src.deletingPathExtension().lastPathComponent).write(to: def, atomically: true, encoding: .utf8)
            let dest = Naming.output(for: src, ext: "pdf", tag: "PDFA")
            try Shell.run("gs", ["-dPDFA=2", "-dBATCH", "-dNOPAUSE", "-dNOOUTERSAVE", "-dQUIET", "-sDEVICE=pdfwrite",
                                 "-sColorConversionStrategy=RGB", "-dPDFACompatibilityPolicy=1",
                                 "--permit-file-read=\(icc.path)", "-sOutputFile=\(dest.path)", def.path, src.path])
            guard isPDFA(dest) else {
                try? FileManager.default.removeItem(at: dest)
                throw DragError("الملف الناتج مش PDF/A", "The result is not PDF/A")
            }
            out.append(dest)
        }
        return ToolResult(files: out, note: T("PDF/A-2b للأرشفة", "PDF/A-2b for archiving"))
    }

    static func findFile(in dir: URL, named name: String) -> URL? {
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        while let u = e?.nextObject() as? URL { if u.lastPathComponent == name { return u } }
        return nil
    }

    static func pdfaDefinition(icc: URL, title: String) -> String {
        let safeTitle = title.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "").replacingOccurrences(of: "\\", with: "")
        return """
        %!
        [ /Title (\(safeTitle)) /DOCINFO pdfmark
        /ICCProfile (\(icc.path)) def
        [/_objdef {icc_PDFA} /type /stream /OBJ pdfmark
        [{icc_PDFA} << /N 3 >> /PUT pdfmark
        [{icc_PDFA} ICCProfile (r) file /PUT pdfmark
        [/_objdef {OutputIntent_PDFA} /type /dict /OBJ pdfmark
        [{OutputIntent_PDFA} << /Type /OutputIntent /S /GTS_PDFA1 /DestOutputProfile {icc_PDFA} /OutputConditionIdentifier (sRGB) >> /PUT pdfmark
        [{Catalog} << /OutputIntents [ {OutputIntent_PDFA} ] >> /PUT pdfmark
        """
    }

    /// Checks the PDF/A marker in the file's XMP metadata.
    static func isPDFA(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        let s = String(decoding: data, as: UTF8.self)
        return s.contains("pdfaid:part") && (s.contains("pdfaid:part>2<") || s.contains("pdfaid:part='2'") || s.contains("pdfaid:part=\"2\""))
    }

    // MARK: Organise pages (window)

    static let organize = Tool(
        id: "pdf.organize", wheel: .tools, ar: "رتّب الصفحات", en: "Organize pages", symbol: "square.grid.3x3.square",
        accepts: { k, _ in k == [.pdf] }, onMain: true
    ) { inputs, _ in
        try PDFOrganizer.show(inputs[0])
        return ToolResult()
    }
}

/// Window with page thumbnails: drag to reorder, rotate, remove, then save a copy.
final class PDFOrganizerModel: ObservableObject {
    struct Page: Identifiable { let id = UUID(); let index: Int; var rotation: Int; let thumb: NSImage }
    @Published var pages: [Page] = []
    @Published var selected: Set<UUID> = []
    let doc: PDFDocument
    let source: URL

    init(_ url: URL) throws {
        source = url
        doc = try PDFTools.open(url)
        pages = (0..<doc.pageCount).compactMap { i in
            guard let p = doc.page(at: i) else { return nil }
            return Page(index: i, rotation: 0, thumb: p.thumbnail(of: NSSize(width: 160, height: 220), for: .mediaBox))
        }
    }

    func rotateSelected() { for i in pages.indices where selected.contains(pages[i].id) { pages[i].rotation = (pages[i].rotation + 90) % 360 } }
    func deleteSelected() { pages.removeAll { selected.contains($0.id) }; selected.removeAll() }
    func move(_ id: UUID, before target: UUID) {
        guard let from = pages.firstIndex(where: { $0.id == id }), let to = pages.firstIndex(where: { $0.id == target }), from != to else { return }
        let p = pages.remove(at: from)
        pages.insert(p, at: to)
    }

    func save() throws -> URL {
        guard !pages.isEmpty else { throw DragError("ما ضل ولا صفحة", "No pages left") }
        let out = PDFDocument()
        for p in pages {
            guard let page = doc.page(at: p.index)?.copy() as? PDFPage else { continue }
            page.rotation = (page.rotation + p.rotation) % 360
            out.insert(page, at: out.pageCount)
        }
        let dest = Naming.output(for: source, ext: "pdf", tag: "sortiert")
        Naming.release(dest)
        guard out.write(to: dest) else { throw DragError("فشل الحفظ", "Saving failed") }
        return dest
    }
}

enum PDFOrganizer {
    private static var windows: [NSWindow] = []

    static func show(_ url: URL) throws {
        let model = try PDFOrganizerModel(url)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        win.title = T("رتّب الصفحات", "Organize pages") + " · " + url.lastPathComponent
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.contentView = NSHostingView(rootView: PDFOrganizerView(model: model, close: { [weak win] in
            win?.close()
            windows.removeAll { $0 === win }
        }).environment(\.layoutDirection, Theme.layout))
        win.center()
        windows.append(win)
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

struct PDFOrganizerView: View {
    @ObservedObject var model: PDFOrganizerModel
    let close: () -> Void
    @State private var dragging: UUID?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(T("\(model.pages.count) صفحة", "\(model.pages.count) pages")).font(.system(size: 15, weight: .bold))
                Spacer()
                Button(T("دوّر ↻", "Rotate ↻")) { model.rotateSelected() }.disabled(model.selected.isEmpty)
                Button(T("شيل المحدد", "Remove selected")) { model.deleteSelected() }.disabled(model.selected.isEmpty)
                Button(T("إلغاء", "Cancel"), action: close).keyboardShortcut(.cancelAction)
                Button(T("احفظ نسخة", "Save copy")) {
                    do { JobCenter.report(T("رتّب الصفحات", "Organize pages"), files: [try model.save()]); close() }
                    catch { JobCenter.report(T("رتّب الصفحات", "Organize pages"), error: error) }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Theme.accent)
            }
            .controlSize(.large).padding(14)
            Text(T("اضغط على صفحة لتحددها (Cmd لأكثر من وحدة). اسحب صفحة فوق ثانية لتغيّر مكانها.",
                   "Click a page to select (Cmd for more). Drag a page onto another to move it."))
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 8)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 18) {
                    ForEach(Array(model.pages.enumerated()), id: \.element.id) { i, page in
                        pageCell(i, page)
                    }
                }.padding(18)
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(Theme.ink)
    }

    private func pageCell(_ i: Int, _ page: PDFOrganizerModel.Page) -> some View {
        let on = model.selected.contains(page.id)
        return VStack(spacing: 6) {
            Image(nsImage: page.thumb).resizable().scaledToFit()
                .rotationEffect(.degrees(Double(page.rotation)))
                .frame(width: 140, height: 190)
                .background(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? Theme.accent : Color.clear, lineWidth: 3))
            Text("\(i + 1)").font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? Theme.accent : Theme.cream)
        }
        .opacity(dragging == page.id ? 0.4 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) {
                if on { model.selected.remove(page.id) } else { model.selected.insert(page.id) }
            } else { model.selected = [page.id] }
        }
        .onDrag { dragging = page.id; return NSItemProvider(object: page.id.uuidString as NSString) }
        .onDrop(of: [.text], delegate: PageDrop(target: page.id, model: model, dragging: $dragging))
    }
}

struct PageDrop: DropDelegate {
    let target: UUID
    let model: PDFOrganizerModel
    @Binding var dragging: UUID?
    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target else { return }
        withAnimation(Theme.fast) { model.move(d, before: target) }
    }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}
