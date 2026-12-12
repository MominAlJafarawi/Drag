import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Starts tools: asks for options when needed, runs in the background, reports the result.
enum JobCenter {
    static var recent: [URL] = []

    static func start(_ tool: Tool, _ urls: [URL]) {
        if tool.fields.isEmpty {
            run(tool, urls, Options(values: tool.defaults()))
        } else {
            OptionsWindow.show(tool, urls) { values in
                Settings.shared.saveOptions(tool.id, values)
                run(tool, urls, Options(values: values))
            }
        }
    }

    static func run(_ tool: Tool, _ urls: [URL], _ options: Options) {
        Log.write("run \(tool.id) files=\(urls.count)")
        if tool.onMain {
            do { finish(tool, try tool.run(urls, options)) } catch { fail(tool, error) }
            return
        }
        Toast.shared.working(tool.title, count: urls.count)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try tool.run(urls, options) }
            DispatchQueue.main.async {
                switch result {
                case .success(let r): finish(tool, r)
                case .failure(let e): fail(tool, e)
                }
            }
        }
    }

    private static func finish(_ tool: Tool, _ r: ToolResult) {
        for f in r.files { Naming.release(f) }
        guard !r.files.isEmpty || r.note != nil else { Toast.shared.hide(); return }
        Log.write("done \(tool.id) out=\(r.files.count)")
        report(tool.title, files: r.files, note: r.note)
    }

    private static func fail(_ tool: Tool, _ error: Error) {
        Log.write("fail \(tool.id): \(error.localizedDescription.prefix(200))")
        report(tool.title, error: error)
    }

    /// Shows a finished result (also used by editor windows).
    static func report(_ title: String, files: [URL], note: String? = nil) {
        recent = Array((files + recent).prefix(8))
        if Settings.shared.sound { NSSound(named: "Tink")?.play() }
        if Settings.shared.revealResults, !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        Toast.shared.done(title, files: files, note: note)
    }

    static func report(_ title: String, error: Error) {
        if Settings.shared.sound { NSSound(named: "Basso")?.play() }
        Toast.shared.failed(title, message: error.localizedDescription)
    }
}

// MARK: - Toast (small result card in the corner)

final class ToastModel: ObservableObject {
    enum State { case working, done, failed }
    @Published var state: State = .working
    @Published var title = ""
    @Published var detail = ""
    @Published var files: [URL] = []
}

final class Toast {
    static let shared = Toast()
    let model = ToastModel()
    private var panel: FloatingPanel?
    private var hideWork: DispatchWorkItem?

    func working(_ tool: String, count: Int) {
        set(.working, T("شغّال: \(tool)", "Working: \(tool)"), count > 1 ? T("\(count) ملفات", "\(count) files") : "", [])
    }

    func done(_ tool: String, files: [URL], note: String?) {
        let name = files.first?.lastPathComponent ?? ""
        let more = files.count > 1 ? T(" و\(files.count - 1) غيره", " +\(files.count - 1)") : ""
        let detail = [name.isEmpty ? nil : name + more, note].compactMap { $0 }.joined(separator: "\n")
        set(.done, T("تم: \(tool)", "Done: \(tool)"), detail, files)
        scheduleHide(after: 5)
    }

    func failed(_ tool: String, message: String) {
        set(.failed, T("ما زبط: \(tool)", "Failed: \(tool)"), message, [])
        scheduleHide(after: 12)
    }

    func hide() { hideWork?.cancel(); panel?.orderOut(nil) }

    private func set(_ s: ToastModel.State, _ title: String, _ detail: String, _ files: [URL]) {
        hideWork?.cancel()
        model.state = s; model.title = title; model.detail = detail; model.files = files
        let p = panel ?? make()
        let height = 58 + (detail.isEmpty ? 0 : min(2, detail.split(separator: "\n").count) * 17) + (files.isEmpty ? 0 : 34)
        let size = NSSize(width: 340, height: CGFloat(height))
        p.setContentSize(size)
        let vf = NSScreen.withMouse().visibleFrame
        p.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 18, y: vf.maxY - size.height - 12))
        p.orderFrontRegardless()
    }

    private func scheduleHide(after s: Double) {
        let w = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    private func make() -> FloatingPanel {
        let p = FloatingPanel(size: NSSize(width: 340, height: 96))
        p.contentView = FirstClickHostingView(rootView: ToastView(model: model).environment(\.layoutDirection, Theme.layout))
        panel = p
        return p
    }
}

struct ToastView: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.cream).lineLimit(1)
                if !model.detail.isEmpty {
                    Text(model.detail).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.state == .done && !model.files.isEmpty {
                    HStack(spacing: 8) {
                        ToastButton(title: T("وريني", "Show")) {
                            NSWorkspace.shared.activateFileViewerSelecting(model.files); Toast.shared.hide()
                        }
                        ToastButton(title: T("حطهم بـ Float", "To Float")) {
                            FloatManager.shared.newFloat(with: model.files); Toast.shared.hide()
                        }
                    }.padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Button { Toast.shared.hide() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).help(T("سكّر", "Close"))
        }
        .padding(14)
        .frame(width: 340, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.ink))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }

    @ViewBuilder private var icon: some View {
        switch model.state {
        case .working: ProgressView().controlSize(.small).tint(Theme.accent)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.accent)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundStyle(Theme.danger)
        }
    }
}

struct ToastButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(hover ? Theme.accent : Theme.inkRaised))
                .foregroundStyle(hover ? Theme.ink : Theme.cream)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.fast) { hover = h } }
    }
}

// MARK: - Options form

final class OptionsWindow: NSObject, NSWindowDelegate {
    private static var current: OptionsWindow?
    private var window: NSWindow?

    static func show(_ tool: Tool, _ urls: [URL], onRun: @escaping ([String: String]) -> Void) {
        current?.window?.close()
        let w = OptionsWindow()
        current = w
        w.open(tool, urls, onRun)
    }

    private func open(_ tool: Tool, _ urls: [URL], _ onRun: @escaping ([String: String]) -> Void) {
        let win = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.level = .floating
        win.isReleasedWhenClosed = false
        win.hidesOnDeactivate = false
        win.backgroundColor = Theme.nsInk
        win.appearance = NSAppearance(named: .darkAqua)
        win.delegate = self
        let view = OptionsView(tool: tool, count: urls.count, values: tool.defaults(),
                               cancel: { [weak win] in win?.close() },
                               run: { [weak win] values in win?.close(); onRun(values) })
            .environment(\.layoutDirection, Theme.layout)
        let host = NSHostingView(rootView: view)
        win.contentView = host
        win.setContentSize(host.fittingSize)
        let p = NSEvent.mouseLocation
        win.setFrameTopLeftPoint(NSPoint(x: p.x - win.frame.width / 2, y: p.y + 40))
        win.constrainToScreen()
        window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { OptionsWindow.current = nil }
}

extension NSWindow {
    func constrainToScreen() {
        let vf = NSScreen.withMouse().visibleFrame
        var f = frame
        f.origin.x = min(max(f.origin.x, vf.minX + 8), vf.maxX - f.width - 8)
        f.origin.y = min(max(f.origin.y, vf.minY + 8), vf.maxY - f.height - 8)
        setFrame(f, display: false)
    }
}

struct OptionsView: View {
    let tool: Tool
    let count: Int
    @State var values: [String: String]
    let cancel: () -> Void
    let run: ([String: String]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: tool.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
                Text(tool.title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.cream)
                Spacer()
                Text(T("\(count) ملف", "\(count) file(s)")).font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            ForEach(tool.fields, id: \.key) { field in
                if visible(field) { row(field) }
            }
            HStack {
                Spacer()
                Button(T("إلغاء", "Cancel"), action: cancel).keyboardShortcut(.cancelAction).controlSize(.large)
                Button(T("نفّذ", "Run")) { run(values) }
                    .keyboardShortcut(.defaultAction).controlSize(.large).tint(Theme.accent)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24).padding(.top, 30).padding(.bottom, 20)
        .frame(width: 400)
    }

    /// The HEX field only matters with a custom colour.
    private func visible(_ f: OptionField) -> Bool {
        f.key == "hex" ? values["bg"] == "custom" : true
    }

    @ViewBuilder private func row(_ f: OptionField) -> some View {
        FieldRow(field: f, value: Binding(get: { values[f.key] ?? f.defaultValue }, set: { values[f.key] = $0 }))
    }
}

/// One option control (choice, number, text, switch or file). Used by the options form and recipes.
struct FieldRow: View {
    let field: OptionField
    @Binding var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .toggle = field.kind {
                Toggle(isOn: Binding(get: { value == "1" }, set: { value = $0 ? "1" : "0" })) {
                    Text(field.label).font(.system(size: 14, weight: .medium))
                }.toggleStyle(.switch).tint(Theme.accent)
            } else {
                Text(field.label).font(.system(size: 13, weight: .semibold)).opacity(0.65)
                switch field.kind {
                case .choice(let options):
                    Picker("", selection: $value) {
                        ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                    }.labelsHidden().pickerStyle(.menu).controlSize(.large).frame(maxWidth: .infinity, alignment: .leading)
                case .number(_, _, let unit):
                    HStack {
                        TextField("", text: $value).textFieldStyle(.roundedBorder).font(.system(size: 15))
                        Text(unit).font(.system(size: 13)).opacity(0.6)
                    }
                case .text(let placeholder):
                    TextField(placeholder, text: $value).textFieldStyle(.roundedBorder).font(.system(size: 15))
                case .file:
                    HStack {
                        Text(value.isEmpty ? T("ما في ملف", "No file") : (value as NSString).lastPathComponent)
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            .help(value)
                        Button(T("اختار…", "Choose…")) {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.png, .pdf, .svg, .jpeg, .heic, .tiff]
                            if panel.runModal() == .OK, let u = panel.url { value = u.path }
                        }
                    }
                case .toggle: EmptyView()
                }
            }
        }
    }
}
