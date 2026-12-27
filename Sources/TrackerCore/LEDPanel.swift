import Foundation

public struct RGB: Equatable, Hashable {
    public var r, g, b: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.r = r; self.g = g; self.b = b }
    public init(_ n: UInt32) { self.init(UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)) }
    public init?(hex: String) { guard let n = UInt32(hex, radix: 16) else { return nil }; self.init(n) }
    public var hex: String { String(format: "%02X%02X%02X", r, g, b) }
}

public struct Trip: Decodable, Equatable {
    public var routeId, routeName, headsign: String
    public var stopId, stopName, routeColor: String?
    public var arrivalTime, departureTime: Int
    public var isRealtime: Bool
}

public enum PanelContent {
    case message(String, RGB)
    case trips([Trip])
    /// A scene from `NightScene.names`, by position.
    case night(Int)
}

/// Redraws the 128×32 display with the firmware's own rules
/// (ported from tjhorner/esphome-transit-tracker).
public struct LEDPanel {
    public static let width = 128, height = 32
    static let limit = 3, ascender = 8, descender = 2, line = 10, fontHeight = 11
    static let live = RGB(0x20FF00), liveDim = RGB(0x00A700), amber = RGB(0xFFA000)

    public private(set) var pixels = [RGB](repeating: RGB(0), count: width * height)
    private var clip: Range<Int>?

    public init() {}

    public static func render(_ content: PanelContent, settings: TrackerSettings, uptime ms: Int, now: Int) -> LEDPanel {
        var p = LEDPanel()
        switch content {
        case .message(let s, let c): p.centered(s, c)
        case .night(let scene): p.pixels = NightScene.draw(scene, uptime: ms, now: now)
        case .trips(let t): p.schedule(t, settings, ms, now)
        }
        return p
    }

    private mutating func dot(_ x: Int, _ y: Int, _ c: RGB) {
        guard x >= 0, y >= 0, x < Self.width, y < Self.height, clip?.contains(x) ?? true else { return }
        pixels[y * Self.width + x] = c
    }

    static func measure(_ s: String) -> (width: Int, offset: Int) {
        var x = 0, minX = 0, any = false
        for u in s.unicodeScalars {
            guard let g = PixelFont.glyphs[u.value] else { x += PixelFont.fallbackAdvance; continue }
            minX = any ? min(minX, x + g.x) : g.x
            any = true
            x += g.advance
        }
        return (x - minX, minX)
    }

    private mutating func text(_ s: String, _ x0: Int, _ y: Int, _ c: RGB) {
        var x = x0
        for u in s.unicodeScalars {
            guard let g = PixelFont.glyphs[u.value] else {
                let w = PixelFont.fallbackAdvance
                for i in 0..<w { dot(x + i, y, c); dot(x + i, y + Self.fontHeight - 1, c) }
                for j in 0..<Self.fontHeight { dot(x, y + j, c); dot(x + w - 1, y + j, c) }
                x += w
                continue
            }
            for i in 0..<(g.width * g.height) where g.bits[i >> 3] & (0x80 >> UInt8(i & 7)) != 0 {
                dot(x + g.x + i % g.width, y + g.y + i / g.width, c)
            }
            x += g.advance
        }
    }

    private mutating func centered(_ s: String, _ c: RGB) {
        let m = Self.measure(s)
        text(s, Self.width / 2 - (m.width + m.offset) / 2, Self.height / 2 - Self.fontHeight / 2, c)
    }

    public static func duration(_ seconds: Int, _ s: TrackerSettings) -> String {
        if seconds < 30 { return s.nowLabel }
        let m = seconds / 60
        if m < 60 { return "\(m)" + (s.timeUnits == "long" ? s.minutesLong : s.timeUnits == "short" ? s.minutesShort : "") }
        return s.timeUnits == "none" ? String(format: "%d:%02d", m / 60, m % 60) : "\(m / 60)\(s.hoursShort)\(m % 60)\(s.minutesShort)"
    }

    /// Applies the abbreviations in the order the firmware does.
    static func shorten(_ headsign: String, _ s: TrackerSettings) -> String {
        var sign = headsign
        for a in s.abbreviations.filter({ !$0.from.isEmpty }).sorted(by: { Array($0.from.utf8).lexicographicallyPrecedes(Array($1.from.utf8)) }) {
            if let r = sign.range(of: a.from, options: .literal) { sign.replaceSubrange(r, with: a.to) }
        }
        return sign
    }

    private mutating func schedule(_ trips: [Trip], _ s: TrackerSettings, _ ms: Int, _ now: Int) {
        struct Row { var name: String, color: RGB, sign: String, time: String, timeW: Int, timeOff: Int, clip: (Int, Int), overflow: Int, live: Bool, leave: Bool }
        // Destinations all start in one column, after the widest route name.
        let names = trips.map { t in s.routeStyles.last { $0.routeID == t.routeId }?.name ?? t.routeName }
        let column = (names.map { Self.measure($0).width }.max() ?? 0) + 3
        let rows = trips.map { t -> Row in
            let sign = Self.shorten(t.headsign, s)
            let style = s.routeStyles.last { $0.routeID == t.routeId }
            let name = style?.name ?? t.routeName
            let left = (s.timeDisplay == "departure" ? t.departureTime : t.arrivalTime) - now, warn = s.extras?.leaveAlert ?? 0
            let time = Self.duration(left, s)
            let tm = Self.measure(time), start = column
            let end = Self.width - tm.width - 2 - (t.isRealtime ? 8 : 0)
            return Row(name: name, color: style?.color ?? t.routeColor.flatMap(RGB.init(hex:)) ?? RGB(0x028e51), sign: sign, time: time,
                       timeW: tm.width, timeOff: tm.offset, clip: (start, end), overflow: Self.measure(sign).width - (end - start), live: t.isRealtime,
                       leave: warn > 0 && left < (warn + 1) * 60)
        }
        let most = rows.map(\.overflow).max() ?? 0
        let cycle = s.scroll && most > 0 ? 6000 + 2 * most * 100 : 0
        var y = (Self.height % (Self.limit * Self.ascender + (Self.limit - 1) * Self.descender)) / 2
        if !s.header.isEmpty { text(s.header, 0, y, RGB(0x00bdbd)); y += Self.line }
        for r in rows {
            text(r.name, 0, y, r.leave ? Self.amber : r.color)
            text(r.time, Self.width + 1 - r.timeW - r.timeOff, y, r.leave ? Self.amber : r.live ? Self.live : RGB(0xa7a7a7))
            if r.live { icon(Self.width - r.timeW - 2, y + Self.line - 6, ms) }
            var shift = 0
            if r.overflow > 0, cycle > 0 {
                let run = r.overflow * 100, c = ms % cycle
                switch c {
                case 5000..<(5000 + run): shift = (c - 5000) / 100
                case (5000 + run)..<(6000 + run): shift = r.overflow
                case (6000 + run)..<(6000 + 2 * run): shift = r.overflow - (c - 6000 - run) / 100
                default: break
                }
            }
            if r.clip.0 < r.clip.1 {
                clip = r.clip.0..<r.clip.1
                text(r.sign, r.clip.0 - shift, y, RGB(0xFFFFFF))
                clip = nil
            }
            y += Self.line
        }
    }

    private static let iconSegments = [[0,0,0,3,3,3],[0,0,3,0,0,0],[0,3,0,0,2,2],[3,0,0,2,0,0],[3,0,2,0,0,1],[3,0,2,0,1,1]]
    private mutating func icon(_ bx: Int, _ by: Int, _ ms: Int) {
        let t = ms % 4000, frame = t < 3000 ? 0 : 1 + (t - 3000) / 200
        for (i, row) in Self.iconSegments.enumerated() {
            for (j, seg) in row.enumerated() where seg != 0 {
                dot(bx - 5 + j, by - 5 + i, frame >= seg && frame <= seg + 2 ? Self.live : Self.liveDim)
            }
        }
    }
}
