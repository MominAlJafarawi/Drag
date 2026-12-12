import AppKit

// Draws the app icon: ink tile, a cream file card with a mint arrow sweeping around it.
let size = 1024.0
let out = CommandLine.arguments[1]
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ink = NSColor(red: 0.090, green: 0.094, blue: 0.106, alpha: 1)
let cream = NSColor(red: 0.961, green: 0.945, blue: 0.918, alpha: 1)
let mint = NSColor(red: 0.369, green: 0.827, blue: 0.639, alpha: 1)

ink.setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 190, yRadius: 190).fill()

// File card, slightly tilted.
let ctx = NSGraphicsContext.current!.cgContext
ctx.saveGState()
ctx.translateBy(x: 512, y: 520)
ctx.rotate(by: -0.12)
cream.setFill()
NSBezierPath(roundedRect: NSRect(x: -150, y: -195, width: 300, height: 390), xRadius: 34, yRadius: 34).fill()
ink.withAlphaComponent(0.18).setFill()
for i in 0..<3 {
    NSBezierPath(roundedRect: NSRect(x: -95, y: 60 - Double(i) * 70, width: i == 2 ? 120 : 190, height: 26), xRadius: 13, yRadius: 13).fill()
}
ctx.restoreGState()

// Mint arc (the wheel) with an arrow head.
let arc = NSBezierPath()
arc.appendArc(withCenter: NSPoint(x: 512, y: 512), radius: 300, startAngle: 200, endAngle: 345, clockwise: false)
arc.lineWidth = 56
arc.lineCapStyle = .round
mint.setStroke()
arc.stroke()
let tip = NSPoint(x: 512 + 300 * cos(345 * Double.pi / 180), y: 512 + 300 * sin(345 * Double.pi / 180))
let head = NSBezierPath()
head.move(to: NSPoint(x: tip.x - 70, y: tip.y + 40))
head.line(to: NSPoint(x: tip.x + 40, y: tip.y + 75))
head.line(to: NSPoint(x: tip.x + 10, y: tip.y - 60))
head.close()
mint.setFill()
head.fill()
img.unlockFocus()

let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
