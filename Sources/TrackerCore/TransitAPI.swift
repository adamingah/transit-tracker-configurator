import Foundation

public struct Feed: Decodable, Identifiable, Hashable {
    public var id: String { code }
    public var code, name: String
    public var description: String?
    public var bounds: [Double]      // west, south, east, north
}

public struct Stop: Codable, Identifiable, Hashable {
    public var id: String { stopId }
    public var stopId, name: String
    public var stopCode: String?
    public var lat, lon: Double
}

public struct Route: Decodable, Identifiable, Hashable {
    public var id: String { routeId }
    public var routeId, name: String
    public var color: String?
    public var headsigns: [String]?
}

/// The public Transit Tracker API: regions, stops and the routes that serve them.
public struct TransitAPI {
    public let base: URL
    public init?(settings: TrackerSettings) {
        guard var c = URLComponents(string: settings.baseURL) else { return nil }
        c.scheme = ["wss", "https"].contains(c.scheme) ? "https" : "http"
        guard let u = c.url else { return nil }
        base = u
    }
    public func feeds() async throws -> [Feed] { try await get("feeds") }
    public func stops(west: Double, south: Double, east: Double, north: Double) async throws -> [Stop] {
        try await get(String(format: "stops/within/%.6f,%.6f,%.6f,%.6f", west, south, east, north))
    }
    public func routes(at stopID: String) async throws -> [Route] { try await get("stops/\(stopID)/routes") }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let (data, response) = try await URLSession.shared.data(from: base.appending(path: path))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

public enum FeedMessage: Equatable {
    case heartbeat, schedule([Trip])

    struct Envelope: Decodable { struct Body: Decodable { var trips: [Trip] }; var event: String; var data: Body? }
    public static func parse(_ text: String) -> FeedMessage? {
        guard let m = try? JSONDecoder().decode(Envelope.self, from: Data(text.utf8)) else { return nil }
        return m.event == "heartbeat" ? .heartbeat : m.event == "schedule" ? .schedule(m.data?.trips ?? []) : nil
    }

    public static func subscription(_ s: TrackerSettings) -> String {
        var data: [String: Any] = ["routeStopPairs": s.value(for: .schedule), "limit": LEDPanel.limit,
                                   "sortByDeparture": s.timeDisplay == "departure", "listMode": s.listMode]
        if !s.feedCode.isEmpty { data["feedCode"] = s.feedCode }
        let json = try! JSONSerialization.data(withJSONObject: ["event": "schedule:subscribe", "data": data], options: .sortedKeys)
        return String(decoding: json, as: UTF8.self)
    }
}
