import AppKit
import CryptoKit

/// A newer version published on GitHub.
struct Release: Equatable {
    let version: String
    let notes: String
    let url: URL
    let sha256: String
}

/// Looks for new releases, and on request downloads one and replaces the app with it.
final class Updater: ObservableObject {
    static let shared = Updater()
    static let repo = "MominAlJafarawi/Drag"
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    enum State: Equatable { case idle, checking, upToDate, installing, failed(String) }
    @Published private(set) var state = State.idle
    @Published private(set) var release: Release?
    /// Set to open the settings on the updates tab.
    @Published var requestedTab: Int?
    static let tab = 5
    var changed: () -> Void = {}
    private var timer: Timer?

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// Reads GitHub's "latest release" answer. Only a download from this repository with a checksum counts.
    static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let tag = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        for asset in assets {
            guard let name = asset["name"] as? String, name.hasSuffix("-mac.zip"),
                  let link = asset["browser_download_url"] as? String,
                  link.hasPrefix("https://github.com/\(repo)/releases/download/"),
                  let url = URL(string: link),
                  let digest = asset["digest"] as? String, digest.hasPrefix("sha256:") else { continue }
            return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                           notes: json["body"] as? String ?? "", url: url, sha256: String(digest.dropFirst(7)))
        }
        return nil
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.autoCheck() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.autoCheck() }
    }

    private func autoCheck() { if Settings.shared.autoUpdate { check(manual: false) } }

    func check(manual: Bool) {
        guard state != .checking, state != .installing else { return }
        state = .checking
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let found = (response as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap(Self.parse) : nil
            DispatchQueue.main.async { self?.finished(found, manual: manual) }
        }.resume()
    }

    private func finished(_ found: Release?, manual: Bool) {
        guard let found else {
            state = manual ? .failed(T("ما قدرت أفحص. تأكد من الإنترنت.", "Could not check. Is the internet on?")) : .idle
            return
        }
        release = Self.newer(found.version, than: Self.current) ? found : nil
        state = release == nil ? .upToDate : .idle
        changed()
        if let release, Settings.shared.notifiedVersion != release.version {
            Settings.shared.notifiedVersion = release.version
            Toast.shared.done(T("في تحديث جديد \(release.version)", "Update \(release.version) is ready"), files: [],
                              note: T("من أيقونة Drag فوق ← تحديث جديد", "Drag menu bar icon → New update"))
        }
    }

    func install() {
        guard let release, state != .installing else { return }
        let app = Bundle.main.bundlePath
        let parent = (app as NSString).deletingLastPathComponent
        if app.contains("/AppTranslocation/") || !FileManager.default.isWritableFile(atPath: parent) {
            state = .failed(T("انقل Drag لمجلد Applications وافتحه من هناك، وبعدين جرّب.",
                              "Move Drag to the Applications folder, open it there, then try again."))
            return
        }
        state = .installing
        Log.write("update download \(release.version)")
        URLSession.shared.downloadTask(with: release.url) { [weak self] file, response, error in
            let result = Result<(URL, URL), Error> {
                guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw error ?? DragError("ما نزل الملف", "The download failed")
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drag-update-\(UUID().uuidString)")
                return (try Self.unpack(file, release: release, into: folder), folder)
            }
            DispatchQueue.main.async {
                do {
                    let (new, folder) = try result.get()
                    try Self.swap(new: new.path, app: app, backup: folder.appendingPathComponent("old.app").path,
                                  after: ProcessInfo.processInfo.processIdentifier)
                    NSApp.terminate(nil)
                } catch {
                    Log.write("update failed: \(error.localizedDescription.prefix(200))")
                    self?.state = .failed(error.localizedDescription)
                }
            }
        }.resume()
    }

    /// Checks the downloaded zip and returns the app inside it.
    static func unpack(_ zip: URL, release: Release, into folder: URL) throws -> URL {
        let data = try Data(contentsOf: zip)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == release.sha256.lowercased() else { throw DragError("الملف وصل ناقص أو متغيّر", "The downloaded file is damaged") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        let app = folder.appendingPathComponent("Drag.app")
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "com.momen.drag",
              info?["CFBundleShortVersionString"] as? String == release.version else {
            throw DragError("الملف مش النسخة المطلوبة", "The file is not the expected version")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", app.path])
        return app
    }

    /// Waits for this app to quit, puts the new one in its place and opens it. The old one comes back if copying fails.
    @discardableResult
    static func swap(new: String, app: String, backup: String, after pid: Int32, reopen: Bool = true) throws -> Process {
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        mv "$3" "$4" && { ditto "$2" "$3" || { rm -rf "$3"; mv "$4" "$3"; }; }
        [ "$5" = open ] && /usr/bin/open -n "$3"
        exit 0
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "drag-update", String(pid), new, app, backup, reopen ? "open" : "-"]
        try p.run()
        return p
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw DragError("ما قدرت أفك التحديث", "Could not unpack the update") }
    }
}
