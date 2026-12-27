import Foundation

public struct TrackerSnapshot {
    public var settings: TrackerSettings
    public var brightness: Double?     // 0...1, 0 when the display is off; not known over USB
    public var name: String?
    public var firmware: String?
    public var signal: String?
    public var network: String?        // the Wi-Fi network, when connected over USB
    public var alert: String?          // the service alert on display
    public var update = FirmwareUpdate()
    public var autoUpdate: Bool?
}

public struct FirmwareUpdate: Equatable {
    public var current = "", latest = "", isAvailable = false, isInstalling = false
    /// False until the tracker has looked for updates since it started.
    public var isChecked = false
    public init() {}
}

/// What both ways of reaching a tracker can do.
public protocol TrackerLink: Sendable {
    func snapshot() async throws -> TrackerSnapshot
    func apply(_ changes: [(entity: Entity, value: String)]) async throws
    func restart() async throws
    func previewNightScene(_ choice: String) async throws
}

public enum TrackerError: LocalizedError {
    case unreachable, notATracker(missing: String), rejected(String), notSaved(String), cannotPreview
    public var errorDescription: String? {
        switch self {
        case .unreachable: "The tracker didn't answer. Check that it's on and on the same Wi-Fi network."
        case .notATracker(let m): "That device answered, but it's missing a setting this app needs (\(m)). It may not be a Transit Tracker, or its firmware may be too old."
        case .cannotPreview: "This tracker's firmware can't preview that scene. Update it to the latest night firmware."
        case .rejected(let e): "The tracker rejected a change (\(e))."
        case .notSaved(let e): "The tracker didn't keep a change (\(e)). Settings before it were sent; reload to see where things stand."
        }
    }
}

/// Talks to the web server built into the tracker's firmware.
public struct TrackerClient: TrackerLink {
    public let host: String
    private let session: URLSession

    public init(host: String) {
        self.host = host
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)
    }

    private func url(_ path: String) throws -> URL {
        let safe = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        guard let u = URL(string: "http://\(host)/\(safe)") else { throw TrackerError.unreachable }
        return u
    }

    /// Reads everything in one short burst from the event stream, then hangs up:
    /// the tracker has room for only a few open connections.
    public func snapshot() async throws -> TrackerSnapshot {
        let found = try await withThrowingTaskGroup(of: [String: [String: Any]].self) { group in
            group.addTask {
                var seen: [String: [String: Any]] = [:]
                // The firmware update entry comes last, so by then any optional settings have arrived too.
                let wanted = Set(Entity.required.map(\.rawValue) + ["light/Display Brightness", "update/Firmware Update"])
                let (bytes, response) = try await session.bytes(from: url("events"))
                defer { bytes.task.cancel() }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TrackerError.unreachable }
                let deadline = Date().addingTimeInterval(6)
                for try await line in bytes.lines {
                    if line.hasPrefix("data: {"), let d = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any],
                       let id = d["id"] as? String { seen[id] = d }
                    if wanted.isSubset(of: seen.keys) || Date() > deadline { break }
                }
                return seen
            }
            group.addTask { try await Task.sleep(for: .seconds(9)); throw TrackerError.unreachable }
            defer { group.cancelAll() }
            return try await group.next()!
        }
        var raw: [Entity: String] = [:]
        for e in Entity.allCases {
            if let v = found[e.rawValue].flatMap({ Self.value(of: e, in: $0) }) { raw[e] = v }
            else if Entity.required.contains(e) { throw TrackerError.notATracker(missing: e.rawValue) }
        }
        return TrackerSnapshot(settings: TrackerSettings(raw: raw), brightness: Self.brightness(found["light/Display Brightness"] ?? [:]),
                               firmware: found["text_sensor/project_version_text"]?["state"] as? String,
                               signal: found["sensor/Wi-Fi Signal"]?["state"] as? String,
                               alert: (found["text_sensor/Service Alert"]?["state"] as? String).flatMap { $0.isEmpty || $0 == "NA" ? nil : $0 },
                               update: Self.update(found["update/Firmware Update"] ?? [:]),
                               autoUpdate: (found["switch/Auto-Update"]?["state"] as? String).map { $0 == "ON" })
    }

    static func update(_ d: [String: Any]) -> FirmwareUpdate {
        var u = FirmwareUpdate()
        u.current = d["current_version"] as? String ?? ""
        u.latest = d["value"] as? String ?? d["latest_version"] as? String ?? ""
        u.isChecked = !["", "UNKNOWN"].contains(d["state"] as? String ?? "")
        u.isAvailable = d["state"] as? String == "UPDATE AVAILABLE"
        u.isInstalling = d["state"] as? String == "INSTALLING"
        return u
    }
    public func installUpdate() async throws { try await post("update/Firmware Update/install") }
    public func setAutoUpdate(_ on: Bool) async throws {
        try await post("switch/Auto-Update/" + (on ? "turn_on" : "turn_off"))
        try await post("button/write_preferences/press")
    }

    /// Numbers report a unit in "state", so read their bare "value" instead.
    static func value(of e: Entity, in d: [String: Any]) -> String? {
        guard e.isNumber else { return d["state"] as? String }
        return d["value"] as? String ?? (d["value"] as? NSNumber)?.stringValue
    }

    private static func brightness(_ d: [String: Any]) -> Double {
        d["state"] as? String == "ON" ? Double(d["brightness"] as? Int ?? 255) / 255 : 0
    }

    public func brightness() async throws -> Double { Self.brightness(try await get("light/Display Brightness")) }

    public func setBrightness(_ level: Double) async throws {
        let n = Int((level * 255).rounded())
        try await n == 0 ? post("light/Display Brightness/turn_off") : post("light/Display Brightness/turn_on", ["brightness": "\(n)"])
    }

    public func restart() async throws { try await post("button/Restart/press") }

    /// Shows a night scene on the tracker for 30 seconds without changing its settings.
    public func previewNightScene(_ choice: String) async throws {
        do { try await post("select/Preview Scene/set", ["option": choice]) }
        catch TrackerError.rejected { throw TrackerError.cannotPreview }
    }

    /// Looks the tracker up once and returns its IPv4 address. Every lookup of a `.local` name
    /// otherwise waits several seconds for an IPv6 answer that never comes.
    public static func resolve(_ name: String) async -> String? {
        await Task.detached {
            var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else { return nil }
            defer { freeaddrinfo(list) }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(first.pointee.ai_addr, first.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            return String(cString: text)
        }.value
    }

    /// Sends each change, reads it back to be sure it stuck, then saves to flash.
    public func apply(_ changes: [(entity: Entity, value: String)]) async throws {
        guard !changes.isEmpty else { return }
        for (entity, value) in changes {
            let id = entity.rawValue
            switch id.prefix(while: { $0 != "/" }) {
            case "text", "number": try await post(id + "/set", ["value": value])
            case "select": try await post(id + "/set", ["option": value])
            default: try await post(id + (value == "ON" ? "/turn_on" : "/turn_off"))
            }
            var kept = false
            for _ in 0..<8 where !kept {
                try await Task.sleep(for: .milliseconds(120))
                let now = Self.value(of: entity, in: try await get(id))
                kept = entity.isNumber ? now.flatMap(Double.init) == Double(value) : now == value
            }
            guard kept else { throw TrackerError.notSaved(id) }
        }
        try await post("button/write_preferences/press")
        if changes.contains(where: { $0.entity.needsReconnect }) { try await post("button/reload_tracker/press") }
    }

    private func get(_ path: String) async throws -> [String: Any] {
        let (data, response) = try await session.data(from: url(path))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let d = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TrackerError.rejected(path) }
        return d
    }

    private func post(_ path: String, _ form: [String: String] = [:]) async throws {
        var r = URLRequest(url: try url(path))
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(Self.encode(form).utf8)
        let (_, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TrackerError.rejected(path) }
    }

    static func encode(_ form: [String: String]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
    }
}
