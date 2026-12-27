import Foundation

public struct WiFiNetwork: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public var name: String
    public var strength: Int   // dBm
    public var secured: Bool
}

/// Talks to the tracker over USB, using the command channel in its firmware: lines of JSON marked "JRPC:"
/// in between ordinary log output.
public actor USBTracker: TrackerLink {
    public nonisolated let path: String
    private let port: SerialPort
    private let queue = DispatchQueue(label: "usb-tracker")
    private var nextID = 1

    /// TRACKER_USB names a stand-in for development.
    public static func ports() -> [String] { ProcessInfo.processInfo.environment["TRACKER_USB"].map { [$0] } ?? SerialPort.candidates() }

    public init(path: String) throws {
        self.path = path
        port = try SerialPort(path: path)
    }

    /// Splits complete "JRPC:" messages out of the stream and leaves any unfinished line behind.
    static func messages(in buffer: inout Data) -> [[String: Any]] {
        var out: [[String: Any]] = []
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer = Data(buffer[(end + 1)...])
            // A log line can be cut short by a reply, so look for the marker anywhere.
            guard let mark = line.range(of: "JRPC:"),
                  let d = try? JSONSerialization.jsonObject(with: Data(line[mark.upperBound...].trimmingCharacters(in: .whitespaces).utf8)) as? [String: Any]
            else { continue }
            out.append(d)
        }
        return out
    }

    /// Waits off the main thread for the first message that matches.
    private func wait(seconds: Double, sending request: Data?, until match: @escaping ([String: Any]) -> Bool) async throws -> [String: Any]? {
        let port = port
        let found: Data? = try await withCheckedThrowingContinuation { done in
            queue.async {
                do {
                    if let request { try port.write(request) }
                    var buffer = Data()
                    let deadline = Date().addingTimeInterval(seconds)
                    while Date() < deadline {
                        buffer.append(try port.read(waitMilliseconds: 50))
                        if let hit = Self.messages(in: &buffer).first(where: match) {
                            return done.resume(returning: try JSONSerialization.data(withJSONObject: hit))
                        }
                    }
                    done.resume(returning: nil)
                } catch { done.resume(throwing: error) }
            }
        }
        return try found.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private func call(_ method: String, _ params: [String: Any] = [:], tries: Int = 2, timeout: Double = 2) async throws -> [String: Any] {
        for _ in 0..<tries {
            let id = nextID
            nextID += 1
            let json = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params], options: .withoutEscapingSlashes)
            // The leading line break ends anything left half-typed on the connection.
            let request = Data("\nJRPC:".utf8) + json + Data("\n".utf8)
            guard let reply = try await wait(seconds: timeout, sending: request, until: { $0["id"] as? Int == id }) else { continue }
            if let e = reply["error"] as? [String: Any] { throw TrackerError.rejected(e["message"] as? String ?? method) }
            return reply["result"] as? [String: Any] ?? [:]
        }
        throw USBError.silent
    }

    private static let types: [Substring: Int] = ["text": 1, "select": 2, "switch": 3]

    /// "select/Night Scene" is "night_scene" here.
    static func address(_ entity: Entity) -> (id: String, type: Int)? {
        let parts = entity.rawValue.split(separator: "/", maxSplits: 1)
        guard let type = types[parts[0]] else { return nil }
        return (parts[1].lowercased().replacingOccurrences(of: " ", with: "_"), type)
    }

    private func read(_ entity: Entity) async throws -> String? {
        guard let a = Self.address(entity) else { return nil }
        do { return try await call("entity.get", ["id": a.id, "type": a.type])["value"] as? String }
        catch TrackerError.rejected { return nil }
    }
    private func set(_ id: String, _ type: Int, _ value: String) async throws {
        _ = try await call("entity.set", ["id": id, "type": type, "value": value])
    }
    private func numbers() async throws -> [Entity: String] {
        let line = try? await call("entity.get", ["id": "number_settings", "type": 1])["value"] as? String
        let parts = (line ?? "").split(separator: ",").map(String.init)
        guard parts.count == Entity.numbers.count else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(Entity.numbers, parts))
    }

    public func snapshot() async throws -> TrackerSnapshot {
        // Opening the port can catch the tracker mid-start, so give the first question more time.
        let info = try await call("device.info", tries: 5)
        var raw = try await numbers()
        for e in Entity.allCases where !e.isNumber {
            if let v = try await read(e) { raw[e] = v }
            else if Entity.required.contains(e) { throw TrackerError.notATracker(missing: e.rawValue) }
        }
        let ip = info["ip_address"] as? String ?? "", network = info["ssid"] as? String ?? ""
        return TrackerSnapshot(settings: TrackerSettings(raw: raw), brightness: nil, name: info["name"] as? String,
                               firmware: info["project_version"] as? String, network: ip.isEmpty || network.isEmpty ? nil : network)
    }

    public func apply(_ changes: [(entity: Entity, value: String)]) async throws {
        guard !changes.isEmpty else { return }
        for (entity, value) in changes where !entity.isNumber {
            guard let a = Self.address(entity) else { continue }
            try await set(a.id, a.type, value)
            guard try await read(entity) == value else { throw TrackerError.notSaved(entity.rawValue) }
        }
        let wanted = changes.filter(\.entity.isNumber)
        if !wanted.isEmpty {
            var all = try await numbers()
            guard !all.isEmpty else { throw TrackerError.notSaved(wanted[0].entity.rawValue) }
            for (e, v) in wanted { all[e] = v }
            try await set("number_settings", 1, Entity.numbers.map { all[$0]! }.joined(separator: ","))
            try await Task.sleep(for: .milliseconds(1300))   // the tracker repeats them back once a second
            let now = try await numbers()
            for (e, v) in wanted where now[e].flatMap(Double.init) != Double(v) { throw TrackerError.notSaved(e.rawValue) }
        }
        try await press("write_preferences")
        if changes.contains(where: { $0.entity.needsReconnect }) { try await press("reload_tracker") }
    }

    private func press(_ id: String) async throws { _ = try await call("button.press", ["id": id]) }

    public func restart() async throws { try await press("restart") }

    public func previewNightScene(_ choice: String) async throws {
        do { try await set("preview_scene", 2, choice) } catch TrackerError.rejected { throw TrackerError.cannotPreview }
    }

    // MARK: Wi-Fi

    public func networks() async throws -> [WiFiNetwork] {
        let list = try await call("wifi.scan")["networks"] as? [[String: Any]] ?? []
        return list.compactMap { n in
            guard let name = n["ssid"] as? String, !name.isEmpty else { return nil }
            return WiFiNetwork(name: name, strength: n["rssi"] as? Int ?? -100, secured: n["auth"] as? Bool ?? true)
        }.sorted { $0.strength > $1.strength }
    }

    /// Joins a network and waits for the outcome. The tracker saves it only if joining works.
    public func join(_ network: String, password: String) async throws {
        _ = try await call("wifi.settings", ["ssid": network, "password": password], tries: 1, timeout: 4)
        let outcome = try await wait(seconds: 40, sending: nil) { ($0["method"] as? String)?.hasPrefix("wifi.connect.") ?? false }
        if outcome?["method"] as? String == "wifi.connect.success" { return }
        // The announcement can slip past in between reads, so ask as well.
        let info = try await call("device.info")
        guard info["ssid"] as? String == network, !(info["ip_address"] as? String ?? "").isEmpty else { throw USBError.wifiFailed }
    }
}
