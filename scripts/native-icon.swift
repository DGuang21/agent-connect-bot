import AppKit
let directory = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        let transform = NSAffineTransform(); transform.scale(by: CGFloat(pixels) / 1024); transform.concat()
        let base = NSBezierPath(roundedRect: NSRect(x: 72, y: 72, width: 880, height: 880), xRadius: 190, yRadius: 190)
        NSGradient(starting: NSColor(red: 0.44, green: 0.40, blue: 0.92, alpha: 1), ending: NSColor(red: 0.25, green: 0.23, blue: 0.66, alpha: 1))!.draw(in: base, angle: -55)
        NSColor.white.withAlphaComponent(0.36).setFill()
        NSBezierPath(roundedRect: NSRect(x: 420, y: 458, width: 370, height: 300), xRadius: 78, yRadius: 78).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 230, y: 310, width: 445, height: 330), xRadius: 88, yRadius: 88).fill()
        let tail = NSBezierPath(); tail.move(to: NSPoint(x: 280, y: 360)); tail.line(to: NSPoint(x: 280, y: 232)); tail.line(to: NSPoint(x: 425, y: 330)); tail.close(); tail.fill()
        NSColor(red: 0.38, green: 0.34, blue: 0.81, alpha: 1).setFill()
        for x in [338, 452, 566] { NSBezierPath(ovalIn: NSRect(x: x - 25, y: 452, width: 50, height: 50)).fill() }
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(directory)/icon_\(size)x\(size)\(suffix).png"))
    }
}
