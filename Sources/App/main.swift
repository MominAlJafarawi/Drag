import AppKit

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--selftest") {
    let dir = i + 1 < args.count ? URL(fileURLWithPath: args[i + 1]) : FileManager.default.temporaryDirectory.appendingPathComponent("drag-selftest")
    exit(SelfTest.run(in: dir) ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
