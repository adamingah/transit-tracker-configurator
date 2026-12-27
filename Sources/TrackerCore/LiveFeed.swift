import Foundation
import Observation

/// Follows the live times for a set of routes, reconnecting as needed.
@MainActor @Observable
public final class LiveFeed {
    public private(set) var trips: [Trip] = []
    public private(set) var isOpen = false
    public private(set) var hasReceived = false
    private var task: Task<Void, Never>?
    private var key: String?

    public init() {}

    public static func key(_ s: TrackerSettings) -> String { s.baseURL + FeedMessage.subscription(s) }

    /// Does nothing if it's already following the same routes.
    public func follow(_ settings: TrackerSettings, after delay: Double = 0) {
        guard Self.key(settings) != key else { return }
        restart(settings, after: delay)
    }
    public func restart(_ settings: TrackerSettings, after delay: Double = 0) {
        key = Self.key(settings)
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled {
                await self?.run(settings)
                if Task.isCancelled { return }
                self?.isOpen = false
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
    public func stop() { task?.cancel(); task = nil; key = nil; trips = []; isOpen = false; hasReceived = false }

    private func run(_ settings: TrackerSettings) async {
        guard !settings.routeStops.isEmpty else { trips = []; isOpen = true; hasReceived = true; return }
        guard settings.problems.isEmpty, let url = URL(string: settings.baseURL) else { return }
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
                try await socket.send(.string(FeedMessage.subscription(settings)))
                while !Task.isCancelled {
                    expectMessage()
                    guard case .string(let text) = try await socket.receive(), !Task.isCancelled else { continue }
                    isOpen = true
                    if case .schedule(let t) = FeedMessage.parse(text) { trips = t; hasReceived = true }
                }
            } catch {}
        } onCancel: { socket.cancel() }
    }
}

/// One arrival in words, with the tracker's own names and abbreviations.
public struct Arrival: Equatable {
    public var route, destination, time: String
    public var minutes: Int

    public static func list(_ trips: [Trip], _ s: TrackerSettings, now: Date = .now) -> [Arrival] {
        trips.map { t in
            let left = (s.timeDisplay == "departure" ? t.departureTime : t.arrivalTime) - Int(now.timeIntervalSince1970)
            return Arrival(route: s.routeStyles.last { $0.routeID == t.routeId }?.name ?? t.routeName, destination: LEDPanel.shorten(t.headsign, s),
                           time: left < 30 ? "Now" : left < 3600 ? "\(left / 60) min" : "\(left / 3600) hr \(left % 3600 / 60) min", minutes: max(0, left / 60))
        }
    }
}
