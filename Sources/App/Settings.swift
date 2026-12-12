import AppKit
import Combine

/// All user settings, stored in UserDefaults. Tests use a separate suite.
final class Settings: ObservableObject {
    static let shared = Settings()
    private(set) var store: UserDefaults = .standard

    func useTestStore() {
        let name = "com.momen.drag.selftest"
        UserDefaults().removePersistentDomain(forName: name)
        store = UserDefaults(suiteName: name)!
    }

    private func value<V>(_ key: String, _ fallback: V) -> V { store.object(forKey: key) as? V ?? fallback }
    private func set(_ key: String, _ v: Any?) { objectWillChange.send(); store.set(v, forKey: key) }

    var language: String { get { value("language", "ar") } set { set("language", newValue) } }
    var sound: Bool { get { value("sound", true) } set { set("sound", newValue) } }
    var revealResults: Bool { get { value("revealResults", false) } set { set("revealResults", newValue) } }
    var firstRunDone: Bool { get { value("firstRunDone", false) } set { set("firstRunDone", newValue) } }

    /// "guide" = name by the drive guide (YYYY-MM-DD_entity_topic_v01), "simple" = name-tag.ext
    var namingMode: String { get { value("namingMode", "guide") } set { set("namingMode", newValue) } }
    var defaultEntity: String { get { value("defaultEntity", "") } set { set("defaultEntity", newValue) } }
    /// "beside" = next to the original, "desktop" = on the Desktop
    var outputPlace: String { get { value("outputPlace", "beside") } set { set("outputPlace", newValue) } }
    var autoUpdate: Bool { get { value("autoUpdate", true) } set { set("autoUpdate", newValue) } }
    var notifiedVersion: String { get { value("notifiedVersion", "") } set { set("notifiedVersion", newValue) } }
    var terminalApp: String { get { value("terminalApp", "Terminal") } set { set("terminalApp", newValue) } }

    func modifiers(for wheel: Wheel) -> NSEvent.ModifierFlags {
        let raw = store.object(forKey: "mods.\(wheel.rawValue)") as? UInt
        return raw.map { NSEvent.ModifierFlags(rawValue: $0) } ?? wheel.defaultModifiers
    }
    func setModifiers(_ m: NSEvent.ModifierFlags, for wheel: Wheel) {
        set("mods.\(wheel.rawValue)", m.rawValue)
    }

    /// Last used options per tool, so the form opens with them.
    func lastOptions(_ toolID: String) -> [String: String] {
        store.dictionary(forKey: "opts.\(toolID)") as? [String: String] ?? [:]
    }
    func saveOptions(_ toolID: String, _ v: [String: String]) { store.set(v, forKey: "opts.\(toolID)") }
}

enum Wheel: String, CaseIterable {
    case convert, tools, actions

    var defaultModifiers: NSEvent.ModifierFlags {
        switch self {
        case .convert: return .shift
        case .tools: return .command
        case .actions: return .control
        }
    }
    var title: String {
        switch self {
        case .convert: return T("تحويل", "Convert")
        case .tools: return T("أدوات", "Tools")
        case .actions: return T("إجراءات", "Actions")
        }
    }
}

/// Modifier choices offered in Settings.
enum ModifierChoice {
    static let all: [(String, NSEvent.ModifierFlags)] = [
        ("⇧ Shift", .shift), ("⌘ Cmd", .command), ("⌃ Ctrl", .control), ("⌥ Option", .option),
        ("⌃⌥", [.control, .option]), ("⇧⌘", [.shift, .command]),
    ]
    static let relevant: NSEvent.ModifierFlags = [.shift, .command, .control, .option]
}
