import Foundation
import NightKit

/// Settings that only exist on firmware with night scenes and adjustable dimming.
public struct NightSettings: Equatable {
    public static let shuffle = "Shuffle"
    public static let modes = ["Fixed times", "Sunset to sunrise", "Never"]
    public var scene = shuffle
    public var dimming = modes[0]
    /// Minutes after midnight.
    public var dimTime = 1380, brightenTime = 360
    /// Percent.
    public var dayBrightness = 100, nightBrightness = 30
    public var latitude = 47.6, longitude = -122.3
    public init() {}
}

public enum NightScene {
    public static let names: [String] = (0..<Int(night_scene_count())).map { String(cString: night_scene_name(Int32($0))) }

    /// The scene the tracker will pick: a named one, or tonight's from the shuffle.
    public static func resolve(_ choice: String, at date: Date = .now, in zone: TimeZone = .current) -> Int {
        if let i = names.firstIndex(of: choice) { return i }
        let local = date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))
        return Int(night_scene_for_night(Int32((local - 43200) / 86400)))   // nights run noon to noon
    }

    /// Scenes from this position on belong to a holiday and stay out of the shuffle.
    public static let firstHoliday = Int(night_shuffle_count())

    /// The holiday scene for the night around a moment, if there is one.
    public static func holiday(at date: Date = .now, calendar: Calendar = .current) -> Int? {
        let c = calendar.dateComponents([.month, .day], from: date.addingTimeInterval(-43200))
        let scene = Int(night_holiday_scene(Int32(c.month!), Int32(c.day!)))
        return scene < 0 ? nil : scene
    }

    static func draw(_ scene: Int, uptime ms: Int, now: Int) -> [RGB] {
        var bytes = [UInt8](repeating: 0, count: LEDPanel.width * LEDPanel.height * 3)
        night_scene_draw(Int32(scene), UInt32(truncatingIfNeeded: ms), Int64(now), 0, &bytes)
        return stride(from: 0, to: bytes.count, by: 3).map { RGB(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) }
    }

    public static func moonName(at date: Date = .now) -> String {
        let names = ["New moon", "Waxing crescent", "First quarter", "Waxing gibbous", "Full moon", "Waning gibbous", "Last quarter", "Waning crescent"]
        return names[Int((night_moon_phase(Int64(date.timeIntervalSince1970)) * 8).rounded()) % 8]
    }
}

/// Sunrise and sunset for a day, found with the same test the tracker uses.
public struct SunTimes {
    public var sunrise, sunset: Date?
    public init(on day: Date = .now, latitude: Double, longitude: Double, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: day)
        var wasDown = night_sun_is_down(Int64(start.timeIntervalSince1970), latitude, longitude)
        for minute in 1...1440 {
            let t = start.addingTimeInterval(Double(minute) * 60)
            let down = night_sun_is_down(Int64(t.timeIntervalSince1970), latitude, longitude)
            if down != wasDown { if down { sunset = t } else { sunrise = t } }
            wasDown = down
        }
    }
}
