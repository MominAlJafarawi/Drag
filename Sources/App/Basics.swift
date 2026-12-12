import AppKit

/// Arabic or English text, picked by the language setting.
func T(_ ar: String, _ en: String) -> String { Settings.shared.language == "ar" ? ar : en }

/// Runs UI work on the main thread, also when already on it.
func onMain(_ body: () -> Void) {
    if Thread.isMainThread { body() } else { DispatchQueue.main.sync(execute: body) }
}

/// An error with a message the user can read.
struct DragError: LocalizedError {
    let message: String
    init(_ ar: String, _ en: String) { message = T(ar, en) }
    init(raw: String) { message = raw }
    var errorDescription: String? { message }
}

/// Small diagnostic log. It holds operation names only, never file contents.
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Drag.log")
    private static let queue = DispatchQueue(label: "drag.log")

    static func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        queue.async {
            let fm = FileManager.default
            if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > 512_000 {
                try? fm.removeItem(at: url)
            }
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            guard let h = try? FileHandle(forWritingTo: url) else { return }
            h.seekToEndOfFile()
            h.write(Data("\(stamp) \(line)\n".utf8))
            try? h.close()
        }
    }
}

/// Start with the Mac: a LaunchAgent in the user's Library (works for ad-hoc signed apps).
enum LoginItem {
    static let label = "com.momen.drag"
    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        let fm = FileManager.default
        if !on {
            try? fm.removeItem(at: plistURL)
            return !isEnabled
        }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
            "RunAtLoad": true,
        ]
        do {
            try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL)
            return true
        } catch {
            Log.write("login item failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Keep the saved path right if the app was moved.
    static func refreshPath() {
        // A copy running from a temporary folder must not become the login item.
        guard isEnabled, !["/private/", "/var/folders/", "/tmp/"].contains(where: Bundle.main.bundlePath.hasPrefix),
              let dict = NSDictionary(contentsOf: plistURL),
              let args = dict["ProgramArguments"] as? [String],
              args.last != Bundle.main.bundlePath else { return }
        set(true)
    }
}
