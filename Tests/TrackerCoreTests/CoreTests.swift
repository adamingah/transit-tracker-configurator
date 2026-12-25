import XCTest
@testable import TrackerCore

final class CoreTests: XCTestCase {
    static let raw: [Entity: String] = [
        .baseURL: "wss://tt.horner.tj/", .feedCode: "", .schedule: "st:40_100479,st:1_71971;st:40_2LINE,st:1_71971,-300",
        .header: "", .abbreviations: "Federal Way Downtown;Airport\nDowntown Redmond;Eastside\n Station;",
        .routeStyles: "st:40_100479;1 Line;28813F\nst:40_2LINE;2 Line;007CAD", .nowLabel: "Now ", .minutesLong: "min ",
        .minutesShort: "m ", .hoursShort: "h ", .timeDisplay: "arrival", .timeUnits: "long", .listMode: "sequential",
        .orientation: "Auto-Detect", .scroll: "OFF",
    ]

    func testSettingsRoundTripUnchanged() {
        let s = TrackerSettings(raw: Self.raw)
        for (entity, value) in Self.raw { XCTAssertEqual(s.value(for: entity), value, entity.rawValue) }
        XCTAssertEqual(s.routeStops[1].offset, -300)
        XCTAssertTrue(s.changes(from: s).isEmpty)
        XCTAssertEqual(s.problems, [])
    }

    func testOnlyEditedSettingsAreSent() {
        let old = TrackerSettings(raw: Self.raw)
        var new = old
        new.header = "Main St"
        new.scroll = true
        XCTAssertEqual(new.changes(from: old).map(\.entity), [.header, .scroll])
    }

    func testProblems() {
        var s = TrackerSettings(raw: Self.raw)
        s.header = String(repeating: "é", count: 128)
        s.abbreviations.append(Abbreviation(from: "a;b", to: ""))
        s.baseURL = "tt.horner.tj"
        XCTAssertEqual(s.problems.count, 3)
    }

    func testFormEncoding() {
        XCTAssertEqual(TrackerClient.encode(["value": "A&B=1;é +\n"]), "value=A%26B%3D1%3B%C3%A9%20%2B%0A")
    }

    func testFeedMessages() {
        XCTAssertEqual(FeedMessage.parse(#"{"event":"heartbeat","data":null}"#), .heartbeat)
        XCTAssertNil(FeedMessage.parse("nope"))
    }

    /// The panel must match the browser mirror pixel for pixel.
    func testPanelMatchesGolden() throws {
        struct Golden: Decodable { struct Case: Decodable { var name: String; var ms: Int; var hex: String }; var trips: [Trip]; var cases: [Case] }
        let file = try XCTUnwrap(Bundle.module.url(forResource: "golden", withExtension: "json", subdirectory: "Fixtures"))
        let golden = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: file))
        for c in golden.cases where c.name != "sky" {
            var s = TrackerSettings(raw: Self.raw)
            s.abbreviations.removeLast()
            switch c.name {
            case "scroll": s.scroll = true
            case "none": s.timeUnits = "none"; s.timeDisplay = "departure"; s.header = "Main St"
            case "short": s.timeUnits = "short"
            default: break
            }
            let p = LEDPanel.render(.trips(golden.trips), settings: s, uptime: c.ms, now: 1_000_000)
            let hex = p.pixels.map { String(format: "%02x%02x%02x", $0.r, $0.g, $0.b) }.joined()
            XCTAssertTrue(hex == c.hex, "\(c.name) differs")
        }
    }

    func testNightSettingsRoundTrip() {
        var raw = Self.raw
        XCTAssertNil(TrackerSettings(raw: raw).night)
        let night: [Entity: String] = [.nightScene: "City train", .dimming: "Sunset to sunrise", .dimTime: "1290", .brightenTime: "405",
                                       .dayBrightness: "90", .nightBrightness: "20", .latitude: "47.6", .longitude: "-122.3"]
        raw.merge(night) { $1 }
        let s = TrackerSettings(raw: raw)
        for (e, v) in night { XCTAssertEqual(s.value(for: e), v, e.rawValue) }
        var new = s
        new.night?.nightBrightness = 15
        XCTAssertEqual(new.changes(from: s).map(\.entity), [.nightBrightness])
        XCTAssertTrue(new.changes(from: TrackerSettings(raw: Self.raw)).isEmpty, "older firmware must not be sent night settings")
    }

    func testShuffleLastsAllNightAndNeverRepeats() {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        var previous = -1, seen = Set<Int>()
        for day in 0..<400 {
            let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 25 + day, hour: 22))!
            let scene = NightScene.resolve("Shuffle", at: evening, in: zone)
            XCTAssertEqual(scene, NightScene.resolve("Shuffle", at: evening.addingTimeInterval(8 * 3600), in: zone))
            XCTAssertNotEqual(scene, previous)
            previous = scene; seen.insert(scene)
        }
        XCTAssertEqual(seen.count, NightScene.names.count)
    }

    func testMoonAndSun() {
        let at = { ISO8601DateFormatter().date(from: $0)! }
        XCTAssertEqual(NightScene.moonName(at: at("2026-12-24T01:28:00Z")), "Full moon")
        XCTAssertEqual(NightScene.moonName(at: at("2026-08-12T17:37:00Z")), "New moon")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let sun = SunTimes(on: at("2026-12-25T20:00:00Z"), latitude: 47.6, longitude: -122.3, calendar: cal)
        XCTAssertEqual(sun.sunrise!.timeIntervalSince(at("2026-12-25T15:56:11Z")), 0, accuracy: 120)
        XCTAssertEqual(sun.sunset!.timeIntervalSince(at("2026-12-26T00:22:38Z")), 0, accuracy: 120)
    }
}
