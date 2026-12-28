import Foundation

public struct RouteStop: Identifiable, Equatable {
    public let id = UUID()
    public var routeID: String
    public var stopID: String
    /// Seconds added to every time. Travel time is stored as a negative offset.
    public var offset: Int
    public init(routeID: String, stopID: String, offset: Int = 0) {
        self.routeID = routeID; self.stopID = stopID; self.offset = offset
    }
    public static func == (a: Self, b: Self) -> Bool { a.routeID == b.routeID && a.stopID == b.stopID && a.offset == b.offset }
}

public struct Abbreviation: Identifiable, Equatable {
    public let id = UUID()
    public var from: String
    public var to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
    public static func == (a: Self, b: Self) -> Bool { a.from == b.from && a.to == b.to }
}

public struct RouteStyle: Identifiable, Equatable {
    public var id: String { routeID }
    public var routeID: String
    public var name: String
    public var color: RGB
    public init(routeID: String, name: String, color: RGB) { self.routeID = routeID; self.name = name; self.color = color }
}

/// One control on the tracker's web server, for example `text/schedule_config`.
public enum Entity: String, CaseIterable {
    case baseURL = "text/base_url_config"
    case feedCode = "text/feed_code_config"
    case schedule = "text/schedule_config"
    case header = "text/header_text_config"
    case abbreviations = "text/abbreviations_config"
    case routeStyles = "text/route_styles_config"
    case nowLabel = "text/now_str_config"
    case minutesLong = "text/min_long_str_config"
    case minutesShort = "text/min_short_str_config"
    case hoursShort = "text/hours_short_str_config"
    case timeDisplay = "select/time_display_config"
    case timeUnits = "select/time_units_config"
    case listMode = "select/list_mode_config"
    case orientation = "select/Display Orientation"
    case scroll = "switch/Scroll Headsigns"
    // Only on firmware with night scenes
    case nightScene = "select/Night Scene"
    case dimming = "select/Dimming"
    case dimTime = "number/Dim Time"
    case brightenTime = "number/Brighten Time"
    case dayBrightness = "number/Day Brightness"
    case nightBrightness = "number/Night Brightness"
    case latitude = "number/Latitude"
    case longitude = "number/Longitude"

    // Only on version 2 of that firmware
    case holidayScenes = "switch/Holiday Scenes"
    case realWeather = "switch/Real Weather"
    case serviceAlerts = "switch/Service Alerts"
    case leaveAlert = "number/Leave Alert"
    case profile1 = "text/Profile 1"
    case profile1Routes = "text/Profile 1 Routes"
    case profile2 = "text/Profile 2"
    case profile2Routes = "text/Profile 2 Routes"

    static let extras: [Entity] = [.holidayScenes, .realWeather, .serviceAlerts, .leaveAlert, .profile1, .profile1Routes, .profile2, .profile2Routes]
    /// In the order the tracker's "Number Settings" text lists them.
    static let numbers: [Entity] = [.dimTime, .brightenTime, .dayBrightness, .nightBrightness, .latitude, .longitude, .leaveAlert]
    static let night: [Entity] = [.nightScene, .dimming, .dimTime, .brightenTime, .dayBrightness, .nightBrightness, .latitude, .longitude]
    static let required = allCases.filter { !night.contains($0) && !extras.contains($0) }
    var isNumber: Bool { rawValue.hasPrefix("number/") }

    /// These only take effect when the tracker next receives a schedule, so it has to reconnect.
    var needsReconnect: Bool {
        switch self {
        case .baseURL, .feedCode, .schedule, .abbreviations, .routeStyles, .timeDisplay, .listMode: true
        default: false
        }
    }
    var isText: Bool { rawValue.hasPrefix("text/") }
}

public struct TrackerSettings: Equatable {
    public static let maxTextBytes = 255
    public static let maxRouteStops = 25

    public var baseURL = "wss://tt.horner.tj/"
    public var feedCode = ""
    public var routeStops: [RouteStop] = []
    public var header = ""
    public var abbreviations: [Abbreviation] = []
    public var routeStyles: [RouteStyle] = []
    public var nowLabel = "Now"
    public var minutesLong = "min"
    public var minutesShort = "m"
    public var hoursShort = "h"
    public var timeDisplay = "arrival"
    public var timeUnits = "long"
    public var listMode = "sequential"
    public var orientation = "Auto-Detect"
    public var scroll = false
    /// Nil when the tracker's firmware doesn't have these settings.
    public var night: NightSettings?
    public var extras: ExtraSettings?

    public init() {}

    /// Builds settings from the raw values the tracker reports.
    public init(raw: [Entity: String]) {
        self.init()
        baseURL = raw[.baseURL] ?? baseURL
        feedCode = raw[.feedCode] ?? feedCode
        routeStops = Self.parseSchedule(raw[.schedule] ?? "")
        header = raw[.header] ?? header
        abbreviations = Self.fields(raw[.abbreviations] ?? "").compactMap { p in
            (1...2).contains(p.count) ? Abbreviation(from: p[0], to: p.count == 2 ? p[1] : "") : nil
        }
        routeStyles = Self.fields(raw[.routeStyles] ?? "").compactMap { p in
            guard p.count == 3, let color = RGB(hex: p[2]) else { return nil }
            return RouteStyle(routeID: p[0], name: p[1], color: color)
        }
        nowLabel = raw[.nowLabel] ?? nowLabel
        minutesLong = raw[.minutesLong] ?? minutesLong
        minutesShort = raw[.minutesShort] ?? minutesShort
        hoursShort = raw[.hoursShort] ?? hoursShort
        timeDisplay = raw[.timeDisplay] ?? timeDisplay
        timeUnits = raw[.timeUnits] ?? timeUnits
        listMode = raw[.listMode] ?? listMode
        orientation = raw[.orientation] ?? orientation
        scroll = raw[.scroll] == "ON"
        /// 0 for anything unusable, such as the "nan" a tracker reports for a number without a value.
        /// Converting that, or something enormous, to Int would crash.
        func number(_ e: Entity) -> Double {
            guard let n = raw[e].flatMap(Double.init), abs(n) < 1_000_000 else { return 0 }
            return n
        }
        if Entity.night.allSatisfy({ raw[$0] != nil }) {
            var n = NightSettings()
            n.scene = raw[.nightScene]!
            n.dimming = raw[.dimming]!
            n.dimTime = Int(number(.dimTime)); n.brightenTime = Int(number(.brightenTime))
            n.dayBrightness = Int(number(.dayBrightness)); n.nightBrightness = Int(number(.nightBrightness))
            n.latitude = number(.latitude); n.longitude = number(.longitude)
            night = n
        }
        if Entity.extras.allSatisfy({ raw[$0] != nil }) {
            var x = ExtraSettings()
            x.holidayScenes = raw[.holidayScenes] == "ON"; x.realWeather = raw[.realWeather] == "ON"; x.serviceAlerts = raw[.serviceAlerts] == "ON"
            x.leaveAlert = Int(number(.leaveAlert))
            x.profiles = [(raw[.profile1]!, raw[.profile1Routes]!), (raw[.profile2]!, raw[.profile2Routes]!)].compactMap { RouteProfile(rule: $0.0, routes: $0.1) }
            extras = x
        }
    }

    public func value(for entity: Entity) -> String {
        switch entity {
        case .baseURL: baseURL
        case .feedCode: feedCode
        case .schedule: Self.schedule(routeStops)
        case .holidayScenes: extras?.holidayScenes == true ? "ON" : "OFF"
        case .realWeather: extras?.realWeather == true ? "ON" : "OFF"
        case .serviceAlerts: extras?.serviceAlerts == true ? "ON" : "OFF"
        case .leaveAlert: "\(extras?.leaveAlert ?? 0)"
        case .profile1: profile(0)?.rule ?? ""
        case .profile1Routes: Self.schedule(profile(0)?.routeStops ?? [])
        case .profile2: profile(1)?.rule ?? ""
        case .profile2Routes: Self.schedule(profile(1)?.routeStops ?? [])
        case .header: header
        case .abbreviations: abbreviations.filter { !$0.from.isEmpty }.map { "\($0.from);\($0.to)" }.joined(separator: "\n")
        case .routeStyles: routeStyles.map { "\($0.routeID);\($0.name);\($0.color.hex)" }.joined(separator: "\n")
        case .nowLabel: nowLabel
        case .minutesLong: minutesLong
        case .minutesShort: minutesShort
        case .hoursShort: hoursShort
        case .timeDisplay: timeDisplay
        case .timeUnits: timeUnits
        case .listMode: listMode
        case .orientation: orientation
        case .scroll: scroll ? "ON" : "OFF"
        case .nightScene: night?.scene ?? ""
        case .dimming: night?.dimming ?? ""
        case .dimTime: night.map { "\($0.dimTime)" } ?? ""
        case .brightenTime: night.map { "\($0.brightenTime)" } ?? ""
        case .dayBrightness: night.map { "\($0.dayBrightness)" } ?? ""
        case .nightBrightness: night.map { "\($0.nightBrightness)" } ?? ""
        case .latitude: night.map { String(format: "%.1f", $0.latitude) } ?? ""
        case .longitude: night.map { String(format: "%.1f", $0.longitude) } ?? ""
        }
    }

    private func profile(_ i: Int) -> RouteProfile? { extras.flatMap { i < $0.profiles.count ? $0.profiles[i] : nil } }
    static func schedule(_ list: [RouteStop]) -> String {
        list.map { "\($0.routeID),\($0.stopID)" + ($0.offset == 0 ? "" : ",\($0.offset)") }.joined(separator: ";")
    }

    /// The profile in charge at a moment, or nil for the everyday routes. The first match wins, as on the tracker.
    public func activeProfile(at date: Date = .now, calendar: Calendar = .current) -> Int? {
        extras?.profiles.firstIndex { $0.isActive(at: date, calendar: calendar) }
    }
    /// The same settings with a profile's routes in place of the everyday ones.
    public func using(profile i: Int?) -> TrackerSettings {
        guard let i, let p = profile(i) else { return self }
        var s = self; s.routeStops = p.routeStops; return s
    }

    /// The controls this tracker has.
    var entities: [Entity] { Entity.required + (night == nil ? [] : Entity.night) + (extras == nil ? [] : Entity.extras) }

    /// Only the controls whose value differs, so untouched settings are never rewritten.
    public func changes(from old: TrackerSettings) -> [(entity: Entity, value: String)] {
        entities.filter(old.entities.contains).compactMap { e in value(for: e) == old.value(for: e) ? nil : (e, value(for: e)) }
    }

    /// Problems that would make the tracker silently ignore or misread a setting.
    public var problems: [String] {
        var out: [String] = []
        let labels: [Entity: String] = [.schedule: "The list of routes", .abbreviations: "The list of abbreviations",
                                        .routeStyles: "The list of route styles", .header: "The header text", .baseURL: "The server address",
                                        .profile1Routes: "The first profile's list of routes", .profile2Routes: "The second profile's list of routes"]
        for e in Entity.allCases where e.isText && value(for: e).utf8.count > Self.maxTextBytes {
            out.append("\(labels[e] ?? "A label") is too long for the tracker (\(value(for: e).utf8.count) of \(Self.maxTextBytes) characters).")
        }
        if routeStops.count > Self.maxRouteStops { out.append("The server allows at most \(Self.maxRouteStops) routes.") }
        for p in extras?.profiles ?? [] {
            if p.name.isEmpty { out.append("Give every profile a name.") }
            else if p.name.contains(";") || p.name.contains("\n") { out.append("Profile names can't contain a semicolon.") }
            else if p.rule.utf8.count > 60 { out.append("The profile name “\(p.name)” is too long.") }
            if p.days.isEmpty { out.append("Choose at least one day for \(p.name.isEmpty ? "every profile" : p.name).") }
            if p.routeStops.count > Self.maxRouteStops { out.append("The server allows at most \(Self.maxRouteStops) routes in \(p.name).") }
        }
        if (abbreviations.flatMap { [$0.from, $0.to] } + routeStyles.map(\.name)).contains(where: { $0.contains(";") || $0.contains("\n") }) {
            out.append("Abbreviations and route names can't contain a semicolon.")
        }
        if let u = URL(string: baseURL), let s = u.scheme, ["ws", "wss", "http", "https"].contains(s), u.host() != nil {} else {
            out.append("The server address must start with wss:// or ws://.")
        }
        return out
    }

    static func parseSchedule(_ s: String) -> [RouteStop] {
        s.split(separator: ";").compactMap { pair in
            let p = pair.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count >= 2, !p[0].isEmpty, !p[1].isEmpty else { return nil }
            return RouteStop(routeID: p[0], stopID: p[1], offset: p.count > 2 ? Int(p[2]) ?? 0 : 0)
        }
    }

    /// Splits lines the way the firmware does: a trailing empty field is dropped.
    static func fields(_ s: String) -> [[String]] {
        s.split(separator: "\n").map { line in
            var p = line.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            if p.last == "" { p.removeLast() }
            return p
        }.filter { !$0.isEmpty }
    }
}
