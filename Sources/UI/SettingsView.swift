import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var s = Settings.shared
    @ObservedObject var updater = Updater.shared
    @State private var login = LoginItem.isEnabled
    @State private var tab = Int(ProcessInfo.processInfo.environment["DRAG_TAB"] ?? "0") ?? 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text(T("عام", "General")).tag(0)
                Text(T("العجلات", "Wheels")).tag(1)
                Text(T("التسمية والحفظ", "Naming")).tag(2)
                Text(T("الوصفات", "Recipes")).tag(3)
                Text(T("الأدوات", "Tools")).tag(4)
                Text(T("التحديثات", "Updates") + (updater.release == nil ? "" : " ●")).tag(Updater.tab)
            }
            .pickerStyle(.segmented).labelsHidden().padding(20)

            Group {
                switch tab {
                case 0: general
                case 1: wheels
                case 2: naming
                case 3: RecipesView()
                case Updater.tab: updates
                default: toolsInfo
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.bottom, 24)
            Spacer(minLength: 0)
        }
        .frame(width: 640, height: 560)
        .font(.system(size: 14))
        .onReceive(updater.$requestedTab) { wanted in
            guard let wanted else { return }
            tab = wanted
            DispatchQueue.main.async { updater.requestedTab = nil }
        }
    }

    private var updates: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let release = updater.release {
                Text(T("✨ في تحديث جديد \(release.version)", "✨ Update \(release.version) is ready")).font(.system(size: 22, weight: .bold))
                if !release.notes.isEmpty {
                    ScrollView { Text(release.notes).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                        .frame(maxHeight: 200).padding(12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                }
                Button(updater.state == .installing ? T("عم ينزل…", "Downloading…") : T("نزّل وثبّت", "Download and install")) { updater.install() }
                    .controlSize(.large).buttonStyle(.borderedProminent).tint(Theme.accent)
                    .disabled(updater.state == .installing)
                Text(T("Drag بيسكر وبيفتح لحاله على النسخة الجديدة. إعداداتك بتضل.", "Drag restarts on the new version. Your settings stay."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(updater.state == .upToDate ? T("معك آخر نسخة ✓", "You have the latest version ✓") : T("نسختك \(Updater.current)", "Your version \(Updater.current)"))
                    .font(.system(size: 18, weight: .semibold))
            }
            if case .failed(let message) = updater.state { Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Divider()
            Button(updater.state == .checking ? T("عم يفحص…", "Checking…") : T("افحص هلأ", "Check now")) { updater.check(manual: true) }
                .disabled(updater.state == .checking || updater.state == .installing)
            Toggle(T("افحص التحديثات لحالك", "Check automatically"), isOn: bind(\.autoUpdate)).toggleStyle(.switch)
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(T("يشتغل لحاله لما يفتح الجهاز", "Start when the Mac starts"), isOn: $login)
                .onChange(of: login) { _, v in LoginItem.set(v) }
            Toggle(T("صوت لما تخلص العملية", "Sound when done"), isOn: bind(\.sound))
            Toggle(T("افتح النتيجة بـ Finder تلقائياً", "Show results in Finder"), isOn: bind(\.revealResults))
            Divider()
            HStack {
                Text(T("اللغة", "Language"))
                Picker("", selection: Binding(get: { s.language }, set: { v in
                    s.language = v
                    AppDelegate.relaunch()
                })) {
                    Text("العربية").tag("ar"); Text("English").tag("en")
                }.labelsHidden().frame(width: 160)
            }
            HStack {
                Text(T("برنامج Terminal", "Terminal app"))
                TextField("Terminal", text: bind(\.terminalApp)).frame(width: 160).textFieldStyle(.roundedBorder)
            }
            Divider()
            Button(T("اقفل Drag", "Quit Drag")) { NSApp.terminate(nil) }
        }.toggleStyle(.switch)
    }

    private var wheels: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(T("اسحب ملف، واضغط الزر وأنت ساحب. العجلة بتطلع تحت الماوس.",
                   "Drag a file and tap the key while dragging. The wheel opens under the mouse."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Wheel.allCases, id: \.self) { w in
                HStack {
                    Text(w.title).font(.system(size: 15, weight: .semibold)).frame(width: 90, alignment: .leading)
                    Picker("", selection: Binding(get: { s.modifiers(for: w).rawValue },
                                                  set: { s.setModifiers(NSEvent.ModifierFlags(rawValue: $0), for: w) })) {
                        ForEach(ModifierChoice.all, id: \.1.rawValue) { Text($0.0).tag($0.1.rawValue) }
                    }.labelsHidden().frame(width: 180)
                }
            }
            if Set(Wheel.allCases.map { s.modifiers(for: $0).rawValue }).count < 3 {
                Label(T("في عجلتين على نفس الزر، غيّر وحدة منهم", "Two wheels share a key, change one"),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }

    private var naming: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(T("طريقة التسمية", "Naming"), selection: bind(\.namingMode)) {
                Text(T("حسب دليل الملفات", "By the file guide")).tag("guide")
                Text(T("الاسم الأصلي + شو انعمل", "Original name + tag")).tag("simple")
            }
            if s.namingMode == "guide" {
                HStack {
                    Text(T("الجهة الافتراضية", "Default entity"))
                    TextField(T("مثلاً PVPro", "e.g. PVPro"), text: bind(\.defaultEntity)).textFieldStyle(.roundedBorder).frame(width: 180)
                }
                Text(T("إذا الملف جوّا «01 العمل/<الشركة>» بياخد اسم الشركة لحاله.",
                       "Files inside \"01 العمل/<Company>\" take the company name."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Picker(T("وين تنحفظ النتيجة", "Save results"), selection: bind(\.outputPlace)) {
                Text(T("جنب الملف الأصلي", "Next to the original")).tag("beside")
                Text(T("على سطح المكتب", "On the Desktop")).tag("desktop")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(T("مثال:", "Example:")).font(.system(size: 12, weight: .semibold))
                Text(example).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
            }.padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            Text(T("ما في إشي بينكتب فوق ملف موجود: إذا الاسم مأخوذ بيصير v02.",
                   "Nothing is ever overwritten: a taken name becomes v02."))
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private var example: String {
        let src = URL(fileURLWithPath: "/Volumes/Momen exte/01 العمل/PVPro/Angebot Mueller.pdf")
        let u = Naming.output(for: src, ext: "pdf", tag: "klein",
                              in: URL(fileURLWithPath: "/nonexistent-preview"))
        Naming.release(u)
        return u.lastPathComponent
    }

    private var toolsInfo: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("البرامج المساعدة", "Helper programs")).font(.system(size: 15, weight: .semibold))
            ForEach(["ffmpeg", "ffprobe", "cwebp"], id: \.self) { name in
                let path = Shell.find(name)
                Label(path.map { "\(name) · \($0)" } ?? T("\(name) مش موجود", "\(name) missing"),
                      systemImage: path == nil ? "xmark.circle" : "checkmark.circle")
                    .foregroundStyle(path == nil ? .red : .primary)
            }
            Divider()
            Text(T("عدد الأدوات: \(Registry.all.count)", "Tools: \(Registry.all.count)"))
            Button(T("افتح ملف السجل", "Open log")) { NSWorkspace.shared.open(Log.url) }
            Text("Drag \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .foregroundStyle(.secondary)
        }
    }

    private func bind<V>(_ kp: ReferenceWritableKeyPath<Settings, V>) -> Binding<V> {
        Binding(get: { s[keyPath: kp] }, set: { s[keyPath: kp] = $0 })
    }
}

/// Short first-run guide: three big steps.
struct WelcomeView: View {
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(T("أهلاً بـ Drag", "Welcome to Drag")).font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.cream)
            Text(T("اسحب أي ملف، واضغط زر وأنت ساحب:", "Drag any file and tap a key while dragging:"))
                .font(.system(size: 17)).foregroundStyle(Theme.muted)
            step("⇧", T("Shift = تحويل", "Shift = Convert"), T("WebP، JPEG، MP3، PDF…", "WebP, JPEG, MP3, PDF…"))
            step("⌘", T("Cmd = أدوات", "Cmd = Tools"), T("ضغط، مقاسات سوشيال، شيل الخلفية…", "Compress, social sizes, remove BG…"))
            step("⌃", T("Ctrl = إجراءات", "Ctrl = Actions"), T("Float، نسخ المسار، AirDrop…", "Float, copy path, AirDrop…"))
            Text(T("بعدين حط الملف على الدائرة اللي بدك ياها وفلّت.", "Then drop the file on the option you want."))
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
            Text(T("لما ينزل تحديث، بتطلع نقطة ● جنب أيقونة Drag فوق.", "When an update arrives, a ● shows next to the Drag icon."))
                .font(.system(size: 14)).foregroundStyle(Theme.muted)
            HStack {
                Spacer()
                Button(T("يلا", "Let's go"), action: done)
                    .keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        }
        .padding(32)
        .frame(width: 480)
        .background(Theme.ink)
        .environment(\.layoutDirection, Theme.layout)
    }

    private func step(_ key: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 16) {
            Text(key).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.ink)
                .frame(width: 54, height: 54).background(RoundedRectangle(cornerRadius: 12).fill(Theme.cream))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.cream)
                Text(sub).font(.system(size: 14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
