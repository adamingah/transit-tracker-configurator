import AppKit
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
    /// Set while connected with a cable instead of over Wi-Fi.
    private(set) var usb: USBTracker?
    private(set) var usbPorts: [String] = []
    private(set) var usbName: String?
    private(set) var usbNetwork: String?
    private(set) var serviceAlert: String?
    private(set) var update = FirmwareUpdate()
    private(set) var autoUpdate: Bool?
    private(set) var isUpdating = false
    var alert: String?
    var notice: String?

    // Settings: `saved` is what the tracker has, `draft` is what's on screen.
    private(set) var saved = TrackerSettings()
    var draft = TrackerSettings() { didSet { if isConnected { feed.follow(previewSettings, after: 0.6) } } }
    var brightness = 1.0

    // Preview
    let feed = LiveFeed()
    /// The profile whose routes are on screen, or nil for the everyday ones.
    var editing: Int? { didSet { if editing != oldValue { feed.follow(previewSettings) } } }

    // Menu bar
    let menuFeed = LiveFeed()
    private(set) var arrivals: [Arrival] = []
    var showNight = false
    /// Scene to preview when the tracker's firmware has no scene setting.
    var previewScene = NightSettings.shuffle

    // Names for the IDs the tracker stores
    private(set) var stopNames = UserDefaults.standard.dictionary(forKey: "stopNames") as? [String: String] ?? [:]
    private(set) var routes: [String: Route] = [:]
    private var lookedUp: Set<String> = []

    private var browser: NWBrowser?

    var isConnected: Bool { connection == .connected }
    var hasChanges: Bool { isConnected && !draft.changes(from: saved).isEmpty }
    var canSend: Bool { hasChanges && !isSending && draft.problems.isEmpty }
    var trackerName: String { usb != nil ? usbName ?? "Tracker on USB" : host.map { $0.replacingOccurrences(of: ".local", with: "") } ?? "No tracker" }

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
        Task { while true { usbPorts = USBTracker.ports(); try? await Task.sleep(for: .seconds(2)) } }
        Task { while true { refreshMenu(); try? await Task.sleep(for: .seconds(5)) } }
    }

    private func discovered(_ names: [String]) {
        found = names
        if let first = names.first, host == nil, usb == nil { Task { await connect(to: first) } }
    }

    func connect(to newHost: String) async {
        usb = nil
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

    func connectUSB(_ path: String) async {
        do {
            let tracker = try USBTracker(path: path)
            host = nil; address = nil; usbName = nil; usb = tracker
            connection = .connecting
            await reload()
        } catch { alert = describe(error) }
    }

    /// Goes back to the last tracker on Wi-Fi, or to the one just set up with a cable.
    func leaveUSB(to newHost: String? = nil) async {
        usb = nil
        if let h = newHost ?? UserDefaults.standard.string(forKey: "host") ?? found.first { await connect(to: h) } else { connection = .searching }
    }

    func reload() async {
        guard let link else { return }
        let name = host, port = usb?.path
        do {
            let s = try await link.snapshot()
            guard name == host, port == usb?.path else { return }
            saved = s.settings
            connection = .connected
            editing = s.settings.activeProfile()
            draft = s.settings
            take(s)
            feed.restart(previewSettings)
            await lookUpNames()
        } catch {
            guard name == host, port == usb?.path else { return }
            connection = .failed(describe(error))
        }
    }

    private func take(_ s: TrackerSnapshot) {
        brightness = s.brightness ?? 1; firmware = s.firmware; signal = s.signal
        usbName = s.name; usbNetwork = s.network; serviceAlert = s.alert; update = s.update; autoUpdate = s.autoUpdate
    }

    private var link: (any TrackerLink)? { usb ?? client }

    private var client: TrackerClient? { host.map { TrackerClient(host: address ?? $0) } }

    func previewNightScene() {
        guard let link, let scene = draft.night?.scene else { return }
        Task { do { try await link.previewNightScene(scene); flash("Showing on the tracker for 30 seconds") } catch { alert = describe(error) } }
    }

    private func flash(_ text: String) {
        notice = text
        Task { try? await Task.sleep(for: .seconds(4)); if notice == text { notice = nil } }
    }

    func revert() { draft = saved }

    func send() async {
        guard canSend, let link else { return }
        isSending = true; notice = nil
        defer { isSending = false }
        let sending = draft
        do {
            try await link.apply(sending.changes(from: saved))
            saved = sending
            flash("Saved to tracker")
        } catch {
            alert = describe(error)
            // Some changes may have landed: learn what the tracker has, but keep the edits.
            if let s = try? await link.snapshot() { saved = s.settings }
        }
    }

    func sendBrightness() {
        guard let client, isConnected else { return }
        let level = brightness
        Task { do { try await client.setBrightness(level) } catch { alert = describe(error) } }
    }

    func restartTracker() {
        guard let link else { return }
        Task {
            do { try await link.restart() } catch { alert = describe(error); return }
            connection = .connecting
            let port = usb?.path
            if port != nil { usb = nil }   // the port disappears during a restart
            try? await Task.sleep(for: .seconds(20))
            if let port { await connectUSB(port) } else { await reload() }
        }
    }

    // MARK: Backup

    func backUp() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(trackerName) \(Date.now.formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Backup(saved, tracker: trackerName).encoded().write(to: url, options: .atomic); flash("Settings backed up") } catch { alert = error.localizedDescription }
    }

    /// Loads a backup as unsent changes, so it can be looked over before anything reaches the tracker.
    func restore() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            draft = try Backup.decode(Data(contentsOf: url)).settings(onto: saved)
            editing = nil
            flash(hasChanges ? "Backup loaded, not sent yet" : "The tracker already matches this backup")
            Task { await lookUpNames() }
        } catch { alert = error.localizedDescription }
    }

    // MARK: Firmware updates

    func setAutoUpdate(_ on: Bool) {
        guard let client else { return }
        autoUpdate = on
        Task { do { try await client.setAutoUpdate(on) } catch { autoUpdate = !on; alert = describe(error) } }
    }

    func installUpdate() {
        guard let client, update.isAvailable, !isUpdating else { return }
        isUpdating = true
        let target = update.latest
        Task {
            defer { isUpdating = false }
            do { try await client.installUpdate() } catch { alert = describe(error); return }
            // The tracker downloads, installs and restarts by itself, showing progress on its display.
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(6))
                guard usb == nil, let s = try? await client.snapshot() else { continue }
                if s.firmware == target { flash("Updated to version \(target)"); await reload(); return }
            }
            alert = "The tracker hasn't reported the new version yet. Its display shows how the update is going. Reload in a few minutes to check."
        }
    }

    // MARK: Wi-Fi setup over USB

    func networks() async throws -> [WiFiNetwork] { try await usb?.networks() ?? [] }
    func join(_ network: String, password: String) async throws {
        guard let usb else { return }
        try await usb.join(network, password: password)
        if let s = try? await usb.snapshot() { take(s) }
        flash("Joined \(network)")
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

    /// The routes being edited: the everyday ones or a profile's.
    var stops: [RouteStop] {
        get { previewSettings.routeStops }
        set { if let i = editing, let x = draft.extras, i < x.profiles.count { draft.extras!.profiles[i].routeStops = newValue } else { draft.routeStops = newValue } }
    }
    private var allStops: [RouteStop] { draft.routeStops + (draft.extras?.profiles.flatMap(\.routeStops) ?? []) }
    var previewSettings: TrackerSettings { draft.using(profile: editing) }
    var profileName: String? { editing.flatMap { i in draft.extras.flatMap { i < $0.profiles.count ? $0.profiles[i].name : nil } } }

    func addProfile() {
        guard let n = draft.extras?.profiles.count, n < ExtraSettings.maxProfiles else { return }
        let first = n == 0
        draft.extras!.profiles.append(RouteProfile(name: first ? "Weekend" : "Commute", days: first ? [0, 6] : [1, 2, 3, 4, 5], start: first ? 0 : 420,
                                                   end: first ? 1440 : 600, routeStops: draft.routeStops))
        editing = n
    }
    func deleteProfile() {
        guard let i = editing, let x = draft.extras, i < x.profiles.count else { return }
        editing = nil
        draft.extras!.profiles.remove(at: i)
    }

    func add(_ route: Route, at stop: Stop) {
        routes[route.routeId] = route
        stopNames[stop.stopId] = stop.name
        UserDefaults.standard.set(stopNames, forKey: "stopNames")
        guard !isSelected(route, at: stop) else { return }
        let offset = stops.first { $0.stopID == stop.stopId }?.offset ?? 0
        stops.append(RouteStop(routeID: route.routeId, stopID: stop.stopId, offset: offset))
    }
    func isSelected(_ route: Route, at stop: Stop) -> Bool {
        stops.contains { $0.routeID == route.routeId && $0.stopID == stop.stopId }
    }
    func remove(routeID: String, stopID: String) {
        stops.removeAll { $0.routeID == routeID && $0.stopID == stopID }
        if !allStops.contains(where: { $0.routeID == routeID }) { draft.routeStyles.removeAll { $0.routeID == routeID } }
    }
    var stopIDs: [String] { stops.reduce(into: []) { if !$0.contains($1.stopID) { $0.append($1.stopID) } } }
    var routeIDs: [String] { allStops.reduce(into: []) { if !$0.contains($1.routeID) { $0.append($1.routeID) } } }

    func stopName(_ id: String) -> String { stopNames[id] ?? feed.trips.first { $0.stopId == id }?.stopName ?? "Stop \(id)" }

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
        for stop in Set(allStops.map(\.stopID)) where !lookedUp.contains(stop) {
            guard let list = try? await api.routes(at: stop) else { continue }
            lookedUp.insert(stop)
            for r in list { routes[r.routeId] = r }
        }
    }

    // MARK: Menu bar

    private func refreshMenu() {
        guard UserDefaults.standard.bool(forKey: "menuBar"), isConnected else { menuFeed.stop(); arrivals = []; return }
        let showing = saved.using(profile: saved.activeProfile())
        menuFeed.follow(showing)
        arrivals = Arrival.list(menuFeed.trips, showing)
    }

    // MARK: Preview

    /// Tonight's holiday scene, if the tracker is set to use it.
    var holiday: Int? { draft.extras?.holidayScenes == true ? NightScene.holiday() : nil }

    /// The chosen scene, or tonight's from the shuffle.
    var tonight: Int { NightScene.resolve(draft.night?.scene ?? previewScene) }

    /// Smooth for scenes and scrolling; otherwise only the live-times icon moves, a few times a second.
    var previewFPS: Double {
        if case .night = panel { return 20 }
        return draft.scroll ? 20 : 5
    }

    var panel: PanelContent {
        if showNight { return .night(tonight) }
        if !feed.hasReceived { return .message("Loading...", RGB(0x252627)) }
        if !feed.trips.isEmpty { return .trips(feed.trips) }
        return draft.night == nil ? .message("No upcoming \(draft.timeDisplay)s", RGB(0x252627)) : .night(holiday ?? tonight)
    }
}
