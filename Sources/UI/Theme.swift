import SwiftUI
import AppKit

/// One small palette: ink panels, cream text, one mint accent.
enum Theme {
    static let ink = Color(red: 0.090, green: 0.094, blue: 0.106)          // #17181B
    static let inkRaised = Color(red: 0.137, green: 0.141, blue: 0.157)    // #232428
    static let line = Color.white.opacity(0.09)
    static let cream = Color(red: 0.961, green: 0.945, blue: 0.918)        // #F5F1EA
    static let muted = Color(red: 0.961, green: 0.945, blue: 0.918).opacity(0.58)
    static let accent = Color(red: 0.369, green: 0.827, blue: 0.639)       // #5ED3A3
    static let danger = Color(red: 0.937, green: 0.451, blue: 0.396)       // #EF7365

    static let nsInk = NSColor(red: 0.090, green: 0.094, blue: 0.106, alpha: 1)
    static let nsInkRaised = NSColor(red: 0.137, green: 0.141, blue: 0.157, alpha: 1)
    static let nsCream = NSColor(red: 0.961, green: 0.945, blue: 0.918, alpha: 1)
    static let nsAccent = NSColor(red: 0.369, green: 0.827, blue: 0.639, alpha: 1)

    static let fast = Animation.easeOut(duration: 0.16)
    static let appear = Animation.spring(response: 0.22, dampingFraction: 0.82)

    static var layout: LayoutDirection { Settings.shared.language == "ar" ? .rightToLeft : .leftToRight }
}

/// Hosting view that takes the first click even when the panel is not key.
final class FirstClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A borderless panel that floats above other apps without stealing focus.
class FloatingPanel: NSPanel {
    var canBecomeKeyOverride = false
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { canBecomeKeyOverride }
}

extension NSScreen {
    static func withMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main ?? screens[0]
    }
}
