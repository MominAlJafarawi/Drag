import AppKit

/// Actions wheel: things done with files, not to them. All run on the main thread.
enum ActionTools {
    static var all: [Tool] { [newFloat, addToFloat, copyPaths, copyFiles, reveal, terminal, airdrop, moveTo, copyTo] }

    static let newFloat = Tool(id: "act.float.new", wheel: .actions, ar: "Float جديد", en: "New Float",
                               symbol: "tray", accepts: Accept.anything, onMain: true) { inputs, _ in
        FloatManager.shared.newFloat(with: inputs)
        return ToolResult()
    }

    static let addToFloat = Tool(id: "act.float.add", wheel: .actions, ar: "زيد على Float", en: "Add to Float",
                                 symbol: "tray.and.arrow.down",
                                 accepts: { k, _ in !k.isEmpty && FloatManager.shared.hasOpenFloat },
                                 onMain: true) { inputs, _ in
        FloatManager.shared.addToLast(inputs)
        return ToolResult()
    }

    static let copyPaths = Tool(id: "act.copypath", wheel: .actions, ar: "انسخ المسار", en: "Copy path",
                                symbol: "link", accepts: Accept.anything, onMain: true) { inputs, _ in
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(inputs.map(\.path).joined(separator: "\n"), forType: .string)
        return ToolResult(note: T("انتسخ المسار", "Path copied"))
    }

    static let copyFiles = Tool(id: "act.copyfiles", wheel: .actions, ar: "انسخ الملفات", en: "Copy files",
                                symbol: "doc.on.clipboard", accepts: Accept.anything, onMain: true) { inputs, _ in
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(inputs as [NSURL])
        return ToolResult(note: T("جاهزين للصق بـ Finder", "Ready to paste in Finder"))
    }

    static let reveal = Tool(id: "act.reveal", wheel: .actions, ar: "وريني بـ Finder", en: "Show in Finder",
                             symbol: "folder", accepts: Accept.anything, onMain: true) { inputs, _ in
        NSWorkspace.shared.activateFileViewerSelecting(inputs)
        return ToolResult()
    }

    static let terminal = Tool(id: "act.terminal", wheel: .actions, ar: "Terminal هون", en: "Terminal here",
                               symbol: "terminal", accepts: { k, _ in k.count == 1 }, onMain: true) { inputs, _ in
        let url = inputs[0]
        let dir = FileKind.of(url) == .folder ? url : url.deletingLastPathComponent()
        let app = Settings.shared.terminalApp
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", app, dir.path]
        try p.run()
        return ToolResult()
    }

    static let airdrop = Tool(id: "act.airdrop", wheel: .actions, ar: "AirDrop", en: "AirDrop",
                              symbol: "airplayaudio", accepts: { k, _ in !k.contains(.folder) && !k.isEmpty },
                              onMain: true) { inputs, _ in
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: inputs) else {
            throw DragError("AirDrop مش متاح هلأ", "AirDrop is not available")
        }
        service.perform(withItems: inputs)
        return ToolResult()
    }

    static let moveTo = Tool(id: "act.move", wheel: .actions, ar: "انقل لـ…", en: "Move to…",
                             symbol: "folder.badge.gearshape", accepts: Accept.anything, onMain: true) { inputs, _ in
        try transfer(inputs, move: true)
    }

    static let copyTo = Tool(id: "act.copyto", wheel: .actions, ar: "انسخ لـ…", en: "Copy to…",
                             symbol: "plus.rectangle.on.folder", accepts: Accept.anything, onMain: true) { inputs, _ in
        try transfer(inputs, move: false)
    }

    /// Moves or copies to a folder the user picks. A taken name gets " 2", nothing is replaced.
    static func transfer(_ inputs: [URL], move: Bool) throws -> ToolResult {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = move ? T("انقل هون", "Move here") : T("انسخ هون", "Copy here")
        guard panel.runModal() == .OK, let dir = panel.url else { return ToolResult() }
        let fm = FileManager.default
        var out: [URL] = []
        for src in inputs {
            var dest = dir.appendingPathComponent(src.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: dest.path) {
                let stem = src.deletingPathExtension().lastPathComponent
                let ext = src.pathExtension
                dest = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
                n += 1
            }
            if move { try fm.moveItem(at: src, to: dest) } else { try fm.copyItem(at: src, to: dest) }
            out.append(dest)
        }
        return ToolResult(files: out)
    }
}
