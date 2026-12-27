import Foundation
import NightKit

/// A set of routes that takes over from the everyday ones on a schedule.
public struct RouteProfile: Equatable {
    public var name = ""
    /// 0 is Sunday.
    public var days: Set<Int> = []
    /// Minutes after midnight. An end at or before the start runs past midnight.
    public var start = 0, end = 1440
    public var routeStops: [RouteStop] = []
    public init(name: String = "", days: Set<Int> = [], start: Int = 0, end: Int = 1440, routeStops: [RouteStop] = []) {
        self.name = name; self.days = days; self.start = start; self.end = end; self.routeStops = routeStops
    }

    init?(rule: String, routes: String) {
        let p = rule.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 4, let start = Int(p[2]), let end = Int(p[3]) else { return nil }
        self.init(name: p[0], days: Set(p[1].compactMap(\.wholeNumberValue)), start: start, end: end, routeStops: TrackerSettings.parseSchedule(routes))
    }
    var rule: String { "\(name);\(days.sorted().map(String.init).joined());\(start);\(end)" }

    public func isActive(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        return !routeStops.isEmpty && tracker_profile_is_active(rule, Int32(c.weekday! - 1), Int32(c.hour! * 60 + c.minute!))
    }
}

/// Settings that arrived with version 2 of the night firmware.
public struct ExtraSettings: Equatable {
    public static let maxProfiles = 2
    public var profiles: [RouteProfile] = []
    /// Minutes, 0 is off.
    public var leaveAlert = 0
    public var holidayScenes = true, realWeather = false, serviceAlerts = false
    public init() {}
}

/// Every setting on a tracker, saved to a file. The Wi-Fi password isn't included: the tracker never reveals it.
public struct Backup: Codable {
    public static let fileExtension = "json"
    var format = "transit-tracker-backup"
    var version = 1
    public var saved: Date
    public var tracker: String
    var settings: [String: String]

    public init(_ s: TrackerSettings, tracker: String, date: Date = .now) {
        saved = date; self.tracker = tracker
        settings = Dictionary(uniqueKeysWithValues: s.entities.map { ($0.rawValue, s.value(for: $0)) })
    }

    public enum Problem: LocalizedError {
        case notABackup, tooNew
        public var errorDescription: String? {
            switch self {
            case .notABackup: "That file isn't a Transit Tracker backup."
            case .tooNew: "That backup was made by a newer version of this app."
            }
        }
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }
    public static func decode(_ data: Data) throws -> Backup {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let b = try? d.decode(Backup.self, from: data), b.format == "transit-tracker-backup" else { throw Problem.notABackup }
        guard b.version == 1 else { throw Problem.tooNew }
        return b
    }

    /// The backed-up settings, limited to the ones this tracker has. Anything the backup lacks stays as it is.
    public func settings(onto current: TrackerSettings) -> TrackerSettings {
        var raw: [Entity: String] = [:]
        for e in current.entities { raw[e] = settings[e.rawValue] ?? current.value(for: e) }
        return TrackerSettings(raw: raw)
    }
}
