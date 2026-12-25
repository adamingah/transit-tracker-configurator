import SwiftUI
import TrackerCore

/// The LED panel, drawn as a bitmap of round lamps.
struct PanelView: View {
    let content: PanelContent
    var settings = TrackerSettings()
    var brightness = 1.0
    var fps = 20.0
    /// Bitmap pixels per lamp: fewer for thumbnails.
    var scale = 8
    @State private var lamps = LampRenderer()

    var body: some View {
        TimelineView(.periodic(from: .distantPast, by: 1 / fps)) { context in
            let ms = Int(ProcessInfo.processInfo.systemUptime * 1000)
            let panel = LEDPanel.render(content, settings: settings, uptime: ms, now: Int(context.date.timeIntervalSince1970))
            if let image = lamps.image(panel, brightness: brightness, scale: scale) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                    .aspectRatio(CGFloat(LEDPanel.width) / CGFloat(LEDPanel.height), contentMode: .fit)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Display preview")
        .accessibilityValue(summary)
    }

    private var summary: String {
        switch content {
        case .night(let i): return NightScene.names[i]
        case .message(let s, _): return s
        case .trips(let trips):
            let now = Int(Date().timeIntervalSince1970)
            return trips.map { "\($0.routeName) to \($0.headsign), \(LEDPanel.duration($0.arrivalTime - now, settings))" }.joined(separator: "; ")
        }
    }
}

/// Turns panel colors into a picture of round lamps, reusing the last picture while nothing changes.
@MainActor private final class LampRenderer {
    private var last: (pixels: [RGB], brightness: Double, scale: Int, image: CGImage)?
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    func image(_ panel: LEDPanel, brightness: Double, scale: Int) -> CGImage? {
        if let last, last.brightness == brightness, last.scale == scale, last.pixels == panel.pixels { return last.image }
        let w = LEDPanel.width * scale, h = LEDPanel.height * scale
        // Softer than the real panel so the night setting stays readable on a monitor.
        let level = brightness == 0 ? 0 : 0.35 + 0.65 * brightness
        let lit = (0...255).map { Int32(18 + max(0, Double($0) - 18) * level) }
        // How much of each bitmap pixel the round lamp covers, 0...256.
        let mask = (0..<(scale * scale)).map { i -> Int32 in
            let c = Double(scale) / 2 - 0.5
            return Int32(256 * min(1, max(0, Double(scale) * 0.44 - hypot(Double(i % scale) - c, Double(i / scale) - c) + 0.5)))
        }
        var out = Data(count: w * h * 4)
        out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let px = raw.bindMemory(to: UInt32.self)
            panel.pixels.withUnsafeBufferPointer { colors in
                mask.withUnsafeBufferPointer { mask in
                    lit.withUnsafeBufferPointer { lit in
                        for i in 0..<colors.count {
                            let c = colors[i], r = lit[Int(c.r)] - 5, g = lit[Int(c.g)] - 5, b = lit[Int(c.b)] - 5
                            let origin = i / LEDPanel.width * scale * w + i % LEDPanel.width * scale
                            for y in 0..<scale {
                                for x in 0..<scale {
                                    let m = mask[y * scale + x]
                                    let red = UInt32(5 + ((r * m) >> 8)), green = UInt32(5 + ((g * m) >> 8)), blue = UInt32(5 + ((b * m) >> 8))
                                    px[origin + y * w + x] = red | (green << 8) | (blue << 16) | 0xFF00_0000
                                }
                            }
                        }
                    }
                }
            }
        }
        guard let data = CGDataProvider(data: out as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: Self.space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        last = (panel.pixels, brightness, scale, image)
        return image
    }
}
