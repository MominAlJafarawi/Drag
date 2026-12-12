import SwiftUI
import AppKit

/// Watches for file drags anywhere on the Mac. A drag with the chosen modifier opens a wheel.
/// It polls the drag pasteboard while the mouse is down, so it needs no special permission.
final class DragMonitor {
    static let shared = DragMonitor()
    private var downMonitor: Any?
    private var timer: Timer?
    private var startCount = 0
    private var shownMods: NSEvent.ModifierFlags = []

    func start() {
        downMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.mouseDown() }
    }

    private func mouseDown() {
        startCount = NSPasteboard(name: .drag).changeCount
        shownMods = []
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            timer?.invalidate(); timer = nil
            WheelController.shared.mouseReleased()
            return
        }
        let pb = NSPasteboard(name: .drag)
        let mods = NSEvent.modifierFlags.intersection(ModifierChoice.relevant)
        // The wheel stays open after the key is let go; another key switches the wheel.
        guard pb.changeCount != startCount, !mods.isEmpty, mods != shownMods,
              let wheel = Wheel.allCases.first(where: { Settings.shared.modifiers(for: $0) == mods }) else { return }
        shownMods = mods
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        WheelController.shared.show(wheel, urls: urls, at: NSEvent.mouseLocation)
    }
}

final class WheelModel: ObservableObject {
    @Published var wheel: Wheel = .tools
    @Published var tools: [Tool] = []
    @Published var highlighted: Int?
    @Published var fileCount = 0
    @Published var visible = false

    var petal: CGFloat { tools.count > 8 ? 66 : 74 }
    var radius: CGFloat {
        let n = CGFloat(max(tools.count, 1))
        return max(118, n * (petal + 12) / (2 * .pi))
    }
    var size: CGFloat { 2 * (radius + petal / 2 + 14) }

    func center(of i: Int) -> CGPoint {
        let angle = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(max(tools.count, 1))
        return CGPoint(x: size / 2 + radius * cos(angle), y: size / 2 + radius * sin(angle))
    }

    /// Petal under a point (SwiftUI coordinates, origin top-left).
    func petal(at p: CGPoint) -> Int? {
        var best: (Int, CGFloat)?
        for i in tools.indices {
            let c = center(of: i)
            let d = hypot(c.x - p.x, c.y - p.y)
            if d < petal * 0.75, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }
}

final class WheelController {
    static let shared = WheelController()
    let model = WheelModel()
    private var panel: FloatingPanel?
    private var urls: [URL] = []

    var isShown: Bool { panel?.isVisible == true }

    func show(_ wheel: Wheel, urls: [URL], at point: NSPoint) {
        self.urls = urls
        model.wheel = wheel
        model.tools = Registry.tools(for: wheel, urls: urls)
        model.fileCount = urls.count
        model.highlighted = nil
        let size = model.size
        let panel = self.panel ?? makePanel()
        panel.setContentSize(NSSize(width: size, height: size))
        var origin = NSPoint(x: point.x - size / 2, y: point.y - size / 2)
        let vf = NSScreen.withMouse().visibleFrame
        origin.x = min(max(origin.x, vf.minX), vf.maxX - size)
        origin.y = min(max(origin.y, vf.minY), vf.maxY - size)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        model.visible = false
        DispatchQueue.main.async { withAnimation(Theme.appear) { self.model.visible = true } }
        Log.write("wheel \(wheel.rawValue) tools=\(model.tools.count) files=\(urls.count)")
    }

    func hide() {
        panel?.orderOut(nil)
        model.visible = false
        model.highlighted = nil
    }

    /// Mouse released without a drop on the wheel: close it a moment later.
    func mouseReleased() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.hide() }
    }

    fileprivate func hover(_ p: CGPoint) {
        let h = model.petal(at: p)
        if h != model.highlighted {
            withAnimation(Theme.fast) { model.highlighted = h }
            if h != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }

    fileprivate func drop(at p: CGPoint, urls dropped: [URL]) -> Bool {
        defer { hide() }
        guard let i = model.petal(at: p), model.tools.indices.contains(i) else { return false }
        let tool = model.tools[i]
        let files = dropped.isEmpty ? urls : dropped
        DispatchQueue.main.async { JobCenter.start(tool, files) }
        return true
    }

    private func makePanel() -> FloatingPanel {
        let p = FloatingPanel(size: NSSize(width: model.size, height: model.size))
        p.level = .popUpMenu
        p.hasShadow = false
        let drop = WheelDropView()
        let host = FirstClickHostingView(rootView: WheelView(model: model).environment(\.layoutDirection, .leftToRight))
        host.translatesAutoresizingMaskIntoConstraints = false
        drop.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: drop.leadingAnchor), host.trailingAnchor.constraint(equalTo: drop.trailingAnchor),
            host.topAnchor.constraint(equalTo: drop.topAnchor), host.bottomAnchor.constraint(equalTo: drop.bottomAnchor),
        ])
        p.contentView = drop
        panel = p
        return p
    }
}

/// Receives the dragged files over the wheel.
final class WheelDropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func point(_ info: NSDraggingInfo) -> CGPoint {
        let p = convert(info.draggingLocation, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        WheelController.shared.hover(point(sender)); return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        WheelController.shared.hover(point(sender)); return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { WheelController.shared.hover(CGPoint(x: -999, y: -999)) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return WheelController.shared.drop(at: point(sender), urls: urls)
    }
}

struct WheelView: View {
    @ObservedObject var model: WheelModel

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.ink.opacity(0.9))
                .overlay(Circle().stroke(Theme.line, lineWidth: 1))
                .frame(width: model.size - 8, height: model.size - 8)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)

            centerLabel

            ForEach(Array(model.tools.enumerated()), id: \.offset) { i, tool in
                PetalView(tool: tool, size: model.petal, on: model.highlighted == i)
                    .position(model.center(of: i))
            }
        }
        .frame(width: model.size, height: model.size)
        .scaleEffect(model.visible ? 1 : 0.86)
        .opacity(model.visible ? 1 : 0)
    }

    private var centerLabel: some View {
        let hovered = model.highlighted.flatMap { model.tools.indices.contains($0) ? model.tools[$0] : nil }
        return VStack(spacing: 4) {
            Text(model.wheel.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.muted)
            Text(hovered?.title ?? (model.tools.isEmpty ? T("ما في أدوات لهالملف", "No tools for this file")
                                                          : T("\(model.fileCount) ملف", "\(model.fileCount) file(s)")))
                .font(.system(size: hovered == nil ? 15 : 17, weight: .bold))
                .foregroundStyle(hovered == nil ? Theme.cream : Theme.accent)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(width: model.radius * 1.15)
        .environment(\.layoutDirection, Theme.layout)
    }
}

struct PetalView: View {
    let tool: Tool
    let size: CGFloat
    let on: Bool

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: tool.symbol)
                .font(.system(size: size * 0.29, weight: .semibold))
            Text(tool.title)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .frame(width: size - 10)
        }
        .foregroundStyle(on ? Theme.ink : Theme.cream)
        .frame(width: size, height: size)
        .background(Circle().fill(on ? Theme.accent : Theme.inkRaised))
        .overlay(Circle().stroke(on ? Color.clear : Theme.line, lineWidth: 1))
        .scaleEffect(on ? 1.12 : 1)
    }
}
