import Foundation
import Network
import Observation
import TrackerCore

@MainActor @Observable
final class AppModel {
    enum Connection: Equatable { case searching, connecting, connected, failed(String) }

    // Tracker
    private(set) var found: [String] = []
    private(set) var host: String?
    private var address: String?     // the host's IP address, looked up once per connection
    private(set) var connection = Connection.searching
    private(set) var firmware: String?
    private(set) var signal: String?
    private(set) var isSending = false
    var alert: String?
    var notice: String?

    // Settings: `saved` is what the tracker has, `draft` is what's on screen.
    private(set) var saved = TrackerSettings()
    var draft = TrackerSettings() { didSet { if feedKey(draft) != feedKey(oldValue) { restartFeed(after: 0.6) } } }
    var brightness = 1.0

    // Preview
    private(set) var trips: [Trip] = []
    private(set) var feedOpen = false
    private(set) var feedReceived = false
    var showNight = false
    /// Scene to preview when the tracker's firmware has no scene setting.
    var previewScene = NightSettings.shuffle

    // Names for the IDs the tracker stores
    private(set) var stopNames = UserDefaults.standard.dictionary(forKey: "stopNames") as? [String: String] ?? [:]
    private(set) var routes: [String: Route] = [:]
    private var lookedUp: Set<String> = []

    private var browser: NWBrowser?
    private var feedTask: Task<Void, Never>?

    var isConnected: Bool { connection == .connected }
    var hasChanges: Bool { isConnected && !draft.changes(from: saved).isEmpty }
    var canSend: Bool { hasChanges && !isSending && draft.problems.isEmpty }
    var trackerName: String { host.map { $0.replacingOccurrences(of: ".local", with: "") } ?? "No tracker" }

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_http._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let names = results.compactMap { r -> String? in
                guard case .service(let name, _, _, _) = r.endpoint, name.hasPrefix("transit-tracker") else { return nil }
                return name + ".local"
            }.sorted()
            Task { @MainActor in self?.discovered(names) }
        }
        b.start(queue: .main)
        browser = b
        if let last = UserDefaults.standard.string(forKey: "host") { Task { await connect(to: last) } }
        Task { await pollBrightness() }
    }

    private func discovered(_ names: [String]) {
        found = names
        if let first = names.first, host == nil { Task { await connect(to: first) } }
    }

    func connect(to newHost: String) async {
        host = newHost
        connection = .connecting
        address = await TrackerClient.resolve(newHost)
        guard host == newHost else { return }
        await reload()
        if case .failed = connection {   // macOS may still be asking about local network access
            try? await Task.sleep(for: .seconds(2))
            guard host == newHost else { return }
            address = await TrackerClient.resolve(newHost)
            await reload()
        }
        if isConnected { UserDefaults.standard.set(newHost, forKey: "host") }
    }

    func reload() async {
        guard let host, let client else { return }
        do {
            let s = try await client.snapshot()
            guard host == self.host else { return }
            saved = s.settings; draft = s.settings
            brightness = s.brightness; firmware = s.firmware; signal = s.signal
            connection = .connected
            restartFeed(after: 0)
            await lookUpNames()
        } catch {
            guard host == self.host else { return }
            connection = .failed(describe(error))
        }
    }

    private var client: TrackerClient? { host.map { TrackerClient(host: address ?? $0) } }

    func previewNightScene() {
        guard let client, let scene = draft.night?.scene else { return }
        Task { do { try await client.previewNightScene(scene); flash("Showing on the tracker for 30 seconds") } catch { alert = describe(error) } }
    }

    private func flash(_ text: String) {
        notice = text
        Task { try? await Task.sleep(for: .seconds(4)); if notice == text { notice = nil } }
    }

    func revert() { draft = saved }

    func send() async {
        guard canSend, let client else { return }
        isSending = true; notice = nil
        defer { isSending = false }
        let sending = draft
        do {
            try await client.apply(sending.changes(from: saved))
            saved = sending
            flash("Saved to tracker")
        } catch {
            alert = describe(error)
            // Some changes may have landed: learn what the tracker has, but keep the edits.
            if let s = try? await client.snapshot() { saved = s.settings }
        }
    }

    func sendBrightness() {
        guard let client, isConnected else { return }
        let level = brightness
        Task { do { try await client.setBrightness(level) } catch { alert = describe(error) } }
    }

    func restartTracker() {
        guard let client else { return }
        Task {
            do { try await client.restart() } catch { alert = describe(error); return }
            connection = .connecting
            try? await Task.sleep(for: .seconds(20))
            await reload()
        }
    }

    private func describe(_ error: Error) -> String {
        error is URLError ? TrackerError.unreachable.localizedDescription : error.localizedDescription
    }

    /// Keeps the preview in step with the buttons on the tracker and night dimming.
    private func pollBrightness() async {
        while true {
            try? await Task.sleep(for: .seconds(30))
            guard let client, isConnected, !isSending else { continue }
            let before = brightness
            if let b = try? await client.brightness(), before == brightness { brightness = b }
        }
    }

    // MARK: Routes

    func add(_ route: Route, at stop: Stop) {
        routes[route.routeId] = route
        stopNames[stop.stopId] = stop.name
        UserDefaults.standard.set(stopNames, forKey: "stopNames")
        guard !isSelected(route, at: stop) else { return }
        let offset = draft.routeStops.first { $0.stopID == stop.stopId }?.offset ?? 0
        draft.routeStops.append(RouteStop(routeID: route.routeId, stopID: stop.stopId, offset: offset))
    }
    func isSelected(_ route: Route, at stop: Stop) -> Bool {
        draft.routeStops.contains { $0.routeID == route.routeId && $0.stopID == stop.stopId }
    }
    func remove(routeID: String, stopID: String) {
        draft.routeStops.removeAll { $0.routeID == routeID && $0.stopID == stopID }
        if !draft.routeStops.contains(where: { $0.routeID == routeID }) { draft.routeStyles.removeAll { $0.routeID == routeID } }
    }
    var stopIDs: [String] { draft.routeStops.reduce(into: []) { if !$0.contains($1.stopID) { $0.append($1.stopID) } } }
    var routeIDs: [String] { draft.routeStops.reduce(into: []) { if !$0.contains($1.routeID) { $0.append($1.routeID) } } }

    func stopName(_ id: String) -> String { stopNames[id] ?? trips.first { $0.stopId == id }?.stopName ?? "Stop \(id)" }

    func style(for routeID: String) -> RouteStyle {
        draft.routeStyles.first { $0.routeID == routeID } ?? defaultStyle(for: routeID)
    }
    private func defaultStyle(for routeID: String) -> RouteStyle {
        RouteStyle(routeID: routeID, name: routes[routeID]?.name ?? routeID,
                   color: routes[routeID]?.color.flatMap(RGB.init(hex:)) ?? RGB(0x028e51))
    }
    func setStyle(_ s: RouteStyle) {
        if let i = draft.routeStyles.firstIndex(where: { $0.routeID == s.routeID }) { draft.routeStyles[i] = s } else { draft.routeStyles.append(s) }
    }
    func clearStyle(_ routeID: String) { draft.routeStyles.removeAll { $0.routeID == routeID } }

    private func lookUpNames() async {
        guard let api = TransitAPI(settings: draft) else { return }
        for stop in stopIDs where !lookedUp.contains(stop) {
            guard let list = try? await api.routes(at: stop) else { continue }
            lookedUp.insert(stop)
            for r in list { routes[r.routeId] = r }
        }
    }

    // MARK: Live preview feed

    private func feedKey(_ s: TrackerSettings) -> String { s.baseURL + FeedMessage.subscription(s) }

    private func restartFeed(after delay: Double) {
        feedTask?.cancel()
        feedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled {
                await self?.runFeed()
                if Task.isCancelled { return }
                self?.feedOpen = false
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func runFeed() async {
        guard !draft.routeStops.isEmpty else { trips = []; feedOpen = true; feedReceived = true; return }
        guard draft.problems.isEmpty, let url = URL(string: draft.baseURL) else { return }
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.resume()
        // The server sends a heartbeat every 30 seconds, so a long silence means the connection died.
        var watchdog: Task<Void, Never>?
        func expectMessage() {
            watchdog?.cancel()
            watchdog = Task { try? await Task.sleep(for: .seconds(75)); if !Task.isCancelled { socket.cancel() } }
        }
        defer { watchdog?.cancel(); socket.cancel(with: .goingAway, reason: nil) }
        await withTaskCancellationHandler {
            do {
                try await socket.send(.string(FeedMessage.subscription(draft)))
                while !Task.isCancelled {
                    expectMessage()
                    guard case .string(let text) = try await socket.receive(), !Task.isCancelled else { continue }
                    feedOpen = true
                    if case .schedule(let t) = FeedMessage.parse(text) { trips = t; feedReceived = true }
                }
            } catch {}
        } onCancel: { socket.cancel() }
    }

    /// The scene the tracker would show if nothing were running.
    var tonight: Int { NightScene.resolve(draft.night?.scene ?? previewScene) }

    /// Smooth for scenes and scrolling; otherwise only the live-times icon moves, a few times a second.
    var previewFPS: Double {
        if case .night = panel { return 20 }
        return draft.scroll ? 20 : 5
    }

    var panel: PanelContent {
        if showNight { return .night(tonight) }
        if !feedReceived { return .message("Loading...", RGB(0x252627)) }
        if !trips.isEmpty { return .trips(trips) }
        return draft.night == nil ? .message("No upcoming \(draft.timeDisplay)s", RGB(0x252627)) : .night(tonight)
    }
}
