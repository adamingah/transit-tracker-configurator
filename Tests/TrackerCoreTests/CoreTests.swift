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

    /// The tracker prints "nan" for a number it has no value for, and a backup file can hold anything.
    func testUnusableNumbersDoNotCrash() {
        for bad in ["nan", "inf", "-inf", "1e30", "NA", ""] {
            var raw = Self.v2
            for e in Entity.numbers { raw[e] = bad }
            let s = TrackerSettings(raw: raw)
            for e in Entity.numbers { XCTAssertEqual(Double(s.value(for: e)), 0, "\(e.rawValue) from \(bad)") }
        }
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
        XCTAssertEqual(seen.count, NightScene.firstHoliday)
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

    static let v2: [Entity: String] = raw.merging([
        .nightScene: "City train", .dimming: "Never", .dimTime: "1290", .brightenTime: "405", .dayBrightness: "90", .nightBrightness: "20", .latitude: "47.6", .longitude: "-122.3",
        .holidayScenes: "ON", .realWeather: "OFF", .serviceAlerts: "ON", .leaveAlert: "3",
        .profile1: "Weekend;06;0;1440", .profile1Routes: "st:40_2LINE,st:1_71971", .profile2: "Late;5;1320;120", .profile2Routes: "st:40_100479,st:1_71971,-300",
    ]) { $1 }

    private func pacific(_ text: String) -> (Date, Calendar) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return (ISO8601DateFormatter().date(from: text)!, cal)
    }

    func testVersion2SettingsRoundTrip() {
        let s = TrackerSettings(raw: Self.v2)
        for (e, v) in Self.v2 { XCTAssertEqual(s.value(for: e), v, e.rawValue) }
        XCTAssertEqual(s.problems, [])
        var new = s
        new.extras!.profiles.remove(at: 0)   // the second one moves up
        XCTAssertEqual(new.changes(from: s).map(\.entity), [.profile1, .profile1Routes, .profile2, .profile2Routes])
        XCTAssertEqual(new.value(for: .profile2), "")
        XCTAssertNil(TrackerSettings(raw: Self.raw).extras)
    }

    func testProfilesTakeTurns() {
        let s = TrackerSettings(raw: Self.v2)
        for (when, expected) in [("2026-12-26T20:00:00-08:00", 0), ("2026-12-28T12:00:00-08:00", nil), ("2027-01-01T23:00:00-08:00", 1),
                                 ("2027-01-02T01:00:00-08:00", 0), ("2027-01-01T21:59:00-08:00", nil)] as [(String, Int?)] {
            let (date, cal) = pacific(when)
            XCTAssertEqual(s.activeProfile(at: date, calendar: cal), expected, when)
        }
        XCTAssertEqual(s.using(profile: 0).value(for: .schedule), "st:40_2LINE,st:1_71971")
        XCTAssertEqual(s.using(profile: nil), s)
    }

    func testHolidays() {
        for (when, name) in [("2026-12-26T20:00:00-08:00", "Holiday lights"), ("2027-01-01T01:00:00-08:00", "Fireworks"), ("2027-10-31T22:00:00-07:00", "Halloween"),
                             ("2027-07-05T01:00:00-07:00", "Fireworks"), ("2027-03-03T22:00:00-08:00", nil)] as [(String, String?)] {
            let (date, cal) = pacific(when)
            XCTAssertEqual(NightScene.holiday(at: date, calendar: cal).map { NightScene.names[$0] }, name, when)
        }
    }

    func testBackup() throws {
        let s = TrackerSettings(raw: Self.v2)
        let backup = try Backup.decode(Backup(s, tracker: "t").encoded())
        XCTAssertEqual(backup.settings(onto: s), s)
        var changed = s; changed.header = "Hi"; changed.extras!.profiles = []; changed.night!.scene = "Clear sky"
        XCTAssertEqual(backup.settings(onto: changed), s)
        // A tracker without the newer settings only gets the ones it knows.
        let old = TrackerSettings(raw: Self.raw)
        XCTAssertNil(backup.settings(onto: old).extras)
        XCTAssertThrowsError(try Backup.decode(Data("{}".utf8)))
    }

    func testLeaveAlertRecolorsDueTrips() {
        func trip(_ at: Int) -> Trip { try! JSONDecoder().decode(Trip.self, from: Data(#"{"routeId":"x","routeName":"9","headsign":"Q","arrivalTime":\#(at),"departureTime":\#(at),"isRealtime":true}"#.utf8)) }
        let amber = RGB(0xFFA000)
        var s = TrackerSettings(raw: Self.v2)
        let count = { (at: Int) in LEDPanel.render(.trips([trip(at)]), settings: s, uptime: 0, now: 0).pixels.filter { $0 == amber }.count }
        XCTAssertGreaterThan(count(239), 10)   // reads "3min"
        XCTAssertEqual(count(240), 0)          // reads "4min"
        s.extras!.leaveAlert = 0
        XCTAssertEqual(LEDPanel.render(.trips([trip(0)]), settings: s, uptime: 0, now: 0).pixels.filter { $0 == amber }.count, 0)
    }

    func testUSBMessagesAreFoundInLogOutput() {
        var data = Data("[D] log\r\n[W] cutJRPC:{\"id\":1}\r\nJRPC:{bad}\r\nJRPC:{\"id\"".utf8)
        XCTAssertEqual(USBTracker.messages(in: &data).map { $0["id"] as? Int }, [1])
        data.append(Data(":2}\r\n".utf8))
        XCTAssertEqual(USBTracker.messages(in: &data).map { $0["id"] as? Int }, [2])
        XCTAssertEqual(USBTracker.address(.nightScene)?.id, "night_scene")
        XCTAssertEqual(USBTracker.address(.schedule)?.id, "schedule_config")
        XCTAssertNil(USBTracker.address(.dimTime))
    }

    func testUpdateState() {
        XCTAssertFalse(TrackerClient.update(["state": "UNKNOWN", "value": ""]).isChecked)
        XCTAssertTrue(TrackerClient.update(["state": "NO UPDATE", "value": "2.0.0"]).isChecked)
        XCTAssertTrue(TrackerClient.update(["state": "UPDATE AVAILABLE", "value": "2.0.1"]).isAvailable)
    }

    func testDestinationsLineUp() {
        let json = #"[{"routeId":"a","routeName":"1 Line","headsign":"HH","arrivalTime":600,"departureTime":600,"isRealtime":false},{"routeId":"b","routeName":"2 Line","headsign":"HH","arrivalTime":900,"departureTime":900,"isRealtime":false}]"#
        let p = LEDPanel.render(.trips(try! JSONDecoder().decode([Trip].self, from: Data(json.utf8))), settings: TrackerSettings(), uptime: 0, now: 0)
        let first = { (rows: Range<Int>) in rows.flatMap { y in (0..<LEDPanel.width).filter { p.pixels[y * LEDPanel.width + $0] == RGB(0xFFFFFF) } }.min()! }
        XCTAssertEqual(first(2..<12), first(12..<22))
    }
}
