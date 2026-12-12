import AppKit
import CryptoKit

extension SelfTest {
    static func registerUpdates() {
        test("update: version order") {
            Updater.newer("1.1.0", than: "1.0") && Updater.newer("1.10", than: "1.9.5")
                && !Updater.newer("1.0.0", than: "1.0") && !Updater.newer("0.9", than: "1.0") ? nil : "wrong order"
        }
        test("update: reads a release, refuses foreign or unchecked files") {
            func json(_ link: String, _ digest: String) -> Data {
                Data("""
                {"tag_name":"v9.1.0","body":"n","assets":[{"name":"Drag-9.1.0-mac.zip","browser_download_url":"\(link)","digest":"\(digest)"}]}
                """.utf8)
            }
            let good = "https://github.com/\(Updater.repo)/releases/download/v9.1.0/Drag-9.1.0-mac.zip"
            guard Updater.parse(json(good, "sha256:ab"))?.version == "9.1.0" else { return "good release not read" }
            if Updater.parse(json("https://example.com/Drag-9.1.0-mac.zip", "sha256:ab")) != nil { return "foreign link accepted" }
            if Updater.parse(json(good, "")) != nil { return "no checksum accepted" }
            return nil
        }
        test("update: unpack checks, then replaces the app") {
            let fm = FileManager.default
            let root = dir.appendingPathComponent("update")
            let built = root.appendingPathComponent("build/Drag.app")
            try fm.createDirectory(at: built.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: Bundle.main.bundleURL, to: built)
            let zip = root.appendingPathComponent("Drag.zip")
            _ = try Shell.run("ditto", ["-c", "-k", "--keepParent", built.path, zip.path])
            let hash = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
            let url = URL(string: "https://github.com/")!
            let bad = Release(version: Updater.current, notes: "", url: url, sha256: "00")
            if (try? Updater.unpack(zip, release: bad, into: root.appendingPathComponent("bad"))) != nil { return "wrong checksum accepted" }
            let new = try Updater.unpack(zip, release: Release(version: Updater.current, notes: "", url: url, sha256: hash),
                                         into: root.appendingPathComponent("new"))
            let installed = root.appendingPathComponent("apps/Drag.app")
            try fm.createDirectory(at: installed, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: installed.appendingPathComponent("old.txt"))
            let done = try Updater.swap(new: new.path, app: installed.path, backup: root.appendingPathComponent("old.app").path,
                                        after: 999_999, reopen: false)
            done.waitUntilExit()
            return fm.fileExists(atPath: installed.appendingPathComponent("Contents/MacOS/Drag").path)
                && !fm.fileExists(atPath: installed.appendingPathComponent("old.txt").path) ? nil : "app not replaced"
        }
    }
}
