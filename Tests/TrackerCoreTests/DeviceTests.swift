import XCTest
@testable import TrackerCore

/// Talks to a real or stand-in tracker. Skipped unless TRACKER_HOST is set.
/// Every setting it changes is put back.
final class DeviceTests: XCTestCase {
    func testChangesAreKeptAndRestored() async throws {
        guard let name = ProcessInfo.processInfo.environment["TRACKER_HOST"] else { throw XCTSkip("TRACKER_HOST not set") }
        let address = await TrackerClient.resolve(name) ?? name
        let client = TrackerClient(host: address)
        let original = try await client.snapshot().settings

        var changed = original
        changed.minutesShort = original.minutesShort + "+&=;é"
        if ProcessInfo.processInfo.environment["TRACKER_TEST_ALL"] != nil {
            changed.routeStops.append(RouteStop(routeID: "st:1_100113", stopID: "st:1_71971", offset: -300))
            changed.abbreviations.append(Abbreviation(from: "Transit Center", to: "TC"))
            changed.routeStyles[0].name = "Line 1"
            changed.header = "Hello"
            changed.timeUnits = "short"; changed.listMode = "nextPerRoute"; changed.timeDisplay = "departure"
            changed.scroll.toggle()
            changed.night?.scene = "Rainy window"; changed.night?.dimming = "Sunset to sunrise"
            changed.night?.dimTime = 1305; changed.night?.nightBrightness = 12; changed.night?.latitude = 45.5
        }
        do {
            try await client.apply(changed.changes(from: original))
            let after = try await client.snapshot().settings
            XCTAssertEqual(after, changed)
        } catch { XCTFail("\(error)") }
        let now = try await client.snapshot().settings
        try await client.apply(original.changes(from: now))
        let restored = try await client.snapshot().settings
        XCTAssertEqual(restored, original)
    }
}
