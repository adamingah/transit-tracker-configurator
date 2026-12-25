// Draws the app icon: the night-sky moon as LEDs. Usage: swift icon.swift <output.iconset>
import AppKit
let dir = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for (size, name) in [(16,"16x16"),(32,"16x16@2x"),(32,"32x32"),(64,"32x32@2x"),(128,"128x128"),(256,"128x128@2x"),(256,"256x256"),(512,"256x256@2x"),(512,"512x512"),(1024,"512x512@2x")] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size), box = NSRect(x: s*0.1, y: s*0.1, width: s*0.8, height: s*0.8)
    NSColor(white: 0.05, alpha: 1).setFill(); NSBezierPath(roundedRect: box, xRadius: s*0.18, yRadius: s*0.18).fill()
    let n = 16, cell = s * 0.66 / CGFloat(n), o = s * 0.17
    for y in 0..<n { for x in 0..<n {
        let dx = Double(x) - 7.5, dy = Double(y) - 7.5
        let l = min(1, max(0, 6.8 - hypot(dx, dy) + 0.5)) * (1 - min(1, max(0, 5.8 - hypot(dx - 3.2, dy - 1.6) + 0.5)))
        let v = max(0.1, l)
        (l > 0.05 ? NSColor(red: v, green: 0.84*v, blue: 0.51*v, alpha: 1) : NSColor(white: 0.13, alpha: 1)).setFill()
        NSBezierPath(ovalIn: NSRect(x: o + CGFloat(x)*cell + cell*0.08, y: o + CGFloat(y)*cell + cell*0.08, width: cell*0.84, height: cell*0.84)).fill()
    } }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon_\(name).png"))
}
