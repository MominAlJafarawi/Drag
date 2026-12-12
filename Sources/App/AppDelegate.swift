import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        Temp.clean()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "hand.point.up.left.and.text", accessibilityDescription: "Drag")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if !Settings.shared.firstRunDone {
            LoginItem.set(true)
            Settings.shared.firstRunDone = true
            showWelcome()
        }
        LoginItem.refreshPath()
        DragMonitor.shared.start()
        Updater.shared.changed = { [weak self] in self?.showUpdateBadge() }
        Updater.shared.start()
        Log.write("start \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "")")
        DebugShow.run(self)
    }

    /// The menu is built when opened, so "recent results" is always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let release = Updater.shared.release {
            add(menu, T("✨ تحديث جديد \(release.version)…", "✨ New update \(release.version)…"), #selector(showUpdate), "")
            menu.addItem(.separator())
        }
        add(menu, T("Float جديد", "New Float"), #selector(newFloat), "n")
        if !JobCenter.recent.isEmpty {
            let sub = NSMenu()
            for url in JobCenter.recent {
                let item = NSMenuItem(title: url.lastPathComponent, action: #selector(revealRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = url
                sub.addItem(item)
            }
            let holder = NSMenuItem(title: T("آخر النتائج", "Recent results"), action: nil, keyEquivalent: "")
            holder.submenu = sub
            menu.addItem(holder)
        }
        menu.addItem(.separator())
        add(menu, T("الإعدادات…", "Settings…"), #selector(showSettings), ",")
        add(menu, T("شرح سريع", "Quick guide"), #selector(showWelcome), "")
        menu.addItem(.separator())
        add(menu, T("اقفل Drag", "Quit Drag"), #selector(quit), "q")
    }

    private func add(_ m: NSMenu, _ title: String, _ sel: Selector, _ key: String) {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        m.addItem(i)
    }

    private func showUpdateBadge() {
        statusItem.length = NSStatusItem.variableLength
        statusItem.button?.title = Updater.shared.release == nil ? "" : " ●"
        statusItem.button?.imagePosition = .imageLeading
    }

    @objc func showUpdate() {
        Updater.shared.requestedTab = Updater.tab
        showSettings()
    }

    @objc func newFloat() { FloatManager.shared.newFloat(with: []) }
    @objc func revealRecent(_ sender: NSMenuItem) {
        if let u = sender.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = T("إعدادات Drag", "Drag Settings")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView().environment(\.layoutDirection, Theme.layout))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showWelcome() {
        let w = welcomeWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 480),
                                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.backgroundColor = Theme.nsInk
        w.contentView = NSHostingView(rootView: WelcomeView { [weak w] in w?.close() })
        w.setContentSize(w.contentView!.fittingSize)
        w.center()
        welcomeWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// Restart to apply a new language.
    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// Test switch: DRAG_SHOW=wheel:tools|float|toast|options:<id>|settings|welcome with DRAG_FILES=path1:path2
enum DebugShow {
    static func run(_ app: AppDelegate) {
        guard let what = ProcessInfo.processInfo.environment["DRAG_SHOW"] else { return }
        let files = (ProcessInfo.processInfo.environment["DRAG_FILES"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        let center = NSPoint(x: NSScreen.main!.frame.midX, y: NSScreen.main!.frame.midY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let parts = what.split(separator: ":").map(String.init)
            switch parts[0] {
            case "wheel":
                let wheel = Wheel(rawValue: parts.count > 1 ? parts[1] : "tools") ?? .tools
                WheelController.shared.show(wheel, urls: files, at: center)
                if parts.count > 2, let i = Int(parts[2]) { WheelController.shared.model.highlighted = i }
            case "float": FloatManager.shared.newFloat(with: files)
            case "toast": Toast.shared.done(T("مقاسات سوشيال", "Social sizes"), files: files, note: "1.2 MB → 310 KB")
            case "options": if let t = Registry.tool(parts[1]) { OptionsWindow.show(t, files) { _ in } }
            case "settings": app.showSettings()
            case "update": app.showUpdate(); Updater.shared.check(manual: true)
                if parts.count > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { Updater.shared.install() } }
            case "organize": if let f = files.first { try? PDFOrganizer.show(f) }
            case "editor":
                let mode: ImageEditor.Mode = parts.count > 1 && parts[1] == "crop" ? .crop : parts.count > 1 && parts[1] == "draw" ? .annotate : .redact
                if let f = files.first { try? ImageEditor.show(f, mode: mode) }
            case "welcome": app.showWelcome()
            default: break
            }
        }
    }
}
