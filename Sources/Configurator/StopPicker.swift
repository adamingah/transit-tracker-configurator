import MapKit
import SwiftUI
import TrackerCore

struct StopPicker: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var camera = MapCameraPosition.region(.init(center: Self.lastCenter, latitudinalMeters: 1100, longitudinalMeters: 1100))
    @State private var stops: [Stop] = []
    @State private var selected: String?
    @State private var routes: [Route]?
    @State private var feeds: [Feed] = []
    @State private var search = ""
    @State private var status: String?
    @State private var loading: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search for a place or address", text: $search).textFieldStyle(.roundedBorder).onSubmit(find)
                Menu("Region") { ForEach(feeds) { f in Button(f.name) { go(to: f) } } }.fixedSize().disabled(feeds.isEmpty)
            }.padding(12)
            HStack(spacing: 0) {
                Map(position: $camera) {
                    ForEach(stops) { s in
                        Annotation(s.name, coordinate: .init(latitude: s.lat, longitude: s.lon)) {
                            Button { selected = s.stopId } label: { pin(s) }.buttonStyle(.plain).help(s.name)
                        }
                        .annotationTitles(.hidden)
                    }
                }
                .onMapCameraChange(frequency: .onEnd) { Self.lastCenter = $0.region.center; load($0.region) }
                .overlay(alignment: .top) {
                    if let status { Text(status).padding(.horizontal, 12).padding(.vertical, 6).background(.regularMaterial, in: .capsule).padding(10) }
                }
                Divider()
                sidebar.frame(width: 250)
            }
            Divider()
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 860, height: 580)
        .task { feeds = (try? await TransitAPI(settings: model.draft)?.feeds()) ?? [] }
        .onChange(of: selected) { loadRoutes() }
    }

    /// Reopens the map where it was left, starting in downtown Seattle.
    private static var lastCenter: CLLocationCoordinate2D {
        get {
            guard let c = UserDefaults.standard.array(forKey: "mapCenter") as? [Double], c.count == 2 else { return .init(latitude: 47.6097, longitude: -122.3331) }
            return .init(latitude: c[0], longitude: c[1])
        }
        set { UserDefaults.standard.set([newValue.latitude, newValue.longitude], forKey: "mapCenter") }
    }

    private func pin(_ s: Stop) -> some View {
        let isSelected = selected == s.stopId
        return Image(systemName: "tram.fill").font(.system(size: isSelected ? 14 : 11)).foregroundStyle(.white)
            .frame(width: isSelected ? 30 : 22, height: isSelected ? 30 : 22)
            .background(model.stopIDs.contains(s.stopId) ? Color.green : .blue, in: .circle)
            .overlay { Circle().strokeBorder(.white, lineWidth: isSelected ? 3 : 1.5) }
            .contentShape(.circle)
    }

    @ViewBuilder private var sidebar: some View {
        if let stop = stops.first(where: { $0.stopId == selected }) {
            VStack(alignment: .leading, spacing: 10) {
                Button("All Stops", systemImage: "chevron.left") { selected = nil }.buttonStyle(.link)
                Text(stop.name).font(.headline)
                if let routes {
                    if routes.isEmpty { Text("No routes stop here right now.").foregroundStyle(.secondary) }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(routes) { r in
                                Toggle(isOn: Binding { model.isSelected(r, at: stop) } set: { $0 ? model.add(r, at: stop) : model.remove(routeID: r.routeId, stopID: stop.stopId) }) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        RouteBadge(style: RouteStyle(routeID: r.routeId, name: r.name, color: r.color.flatMap(RGB.init(hex:)) ?? RGB(0x028e51)))
                                        if let h = r.headsigns, !h.isEmpty { Text(h.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        } else if stops.isEmpty {
            Text("Move the map to find stops, then pick their routes.").foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(stops.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { s in
                Button { selected = s.stopId } label: {
                    HStack {
                        Text(s.name)
                        Spacer()
                        if model.stopIDs.contains(s.stopId) { Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("Added") }
                    }.contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
    }

    private func load(_ r: MKCoordinateRegion) {
        loading?.cancel()
        let km2 = r.span.latitudeDelta * 111.3 * r.span.longitudeDelta * 111.3 * cos(r.center.latitude * .pi / 180)
        guard km2 < 4.9 else { status = "Zoom in to see stops"; return }   // the server's limit is 5 km²
        loading = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let api = TransitAPI(settings: model.draft) else { return }
            do {
                let new = try await api.stops(west: r.center.longitude - r.span.longitudeDelta / 2, south: r.center.latitude - r.span.latitudeDelta / 2,
                                              east: r.center.longitude + r.span.longitudeDelta / 2, north: r.center.latitude + r.span.latitudeDelta / 2)
                guard !Task.isCancelled else { return }
                // Keep the chosen stop so its routes stay open while the map moves.
                let kept = stops.first { s in s.stopId == selected && !new.contains(s) }
                stops = new + (kept.map { [$0] } ?? [])
                status = new.isEmpty ? "No stops here" : nil
            } catch { if !Task.isCancelled { status = "Couldn't load stops" } }
        }
    }

    private func loadRoutes() {
        routes = nil
        guard let id = selected, let api = TransitAPI(settings: model.draft) else { return }
        Task {
            do { let r = try await api.routes(at: id); if selected == id { routes = r } }
            catch { if selected == id { routes = []; status = "Couldn't load routes" } }
        }
    }

    private func find() {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = search
        Task {
            if let hit = try? await MKLocalSearch(request: request).start().mapItems.first {
                camera = .region(.init(center: hit.placemark.coordinate, latitudinalMeters: 1100, longitudinalMeters: 1100))
            } else { status = "No match for “\(search)”" }
        }
    }

    private func go(to f: Feed) {
        guard f.bounds.count == 4 else { return }
        camera = .region(.init(center: .init(latitude: (f.bounds[1] + f.bounds[3]) / 2, longitude: (f.bounds[0] + f.bounds[2]) / 2),
                               span: .init(latitudeDelta: f.bounds[3] - f.bounds[1], longitudeDelta: f.bounds[2] - f.bounds[0])))
    }
}
