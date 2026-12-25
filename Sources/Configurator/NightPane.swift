import MapKit
import SwiftUI
import TrackerCore

struct NightPane: View {
    @Bindable var model: AppModel
    @State private var place = ""
    @State private var placeStatus: String?

    var body: some View {
        Form {
            if model.draft.night == nil {
                Label("Preview only. This tracker needs the night firmware before scenes and dimming can be changed.", systemImage: "info.circle")
            }
            scenes
            if model.draft.night != nil { dimming }
        }
    }

    private var night: Binding<NightSettings> {
        Binding { model.draft.night ?? NightSettings() } set: { model.draft.night = $0 }
    }

    private var scenes: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                tile(NightSettings.shuffle, scene: NightScene.resolve(NightSettings.shuffle), caption: "Shuffle nightly")
                ForEach(Array(NightScene.names.enumerated()), id: \.offset) { i, name in tile(name, scene: i, caption: name) }
            }.padding(.vertical, 4)
        } header: { Text("Night scene") } footer: { Footnote("Shown when nothing is running. Tonight's moon: \(NightScene.moonName().lowercased()).") }
    }

    private func tile(_ choice: String, scene: Int, caption: String) -> some View {
        let chosen = (model.draft.night?.scene ?? model.previewScene) == choice
        return Button {
            if model.draft.night == nil { model.previewScene = choice } else { night.wrappedValue.scene = choice }
            model.showNight = true
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                PanelView(content: .night(scene), fps: 8, scale: 4).padding(4).background(.black, in: .rect(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 2.5) }
                HStack(spacing: 4) {
                    if choice == NightSettings.shuffle { Image(systemName: "shuffle").foregroundStyle(.secondary) }
                    Text(caption)
                    Spacer(minLength: 0)
                    if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                }.font(.callout)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caption)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var dimming: some View {
        Section("Dimming") {
            Picker("Dim the display", selection: night.dimming) {
                Text("At set times").tag(NightSettings.modes[0]); Text("Sunset to sunrise").tag(NightSettings.modes[1]); Text("Never").tag(NightSettings.modes[2])
            }
            if night.wrappedValue.dimming == NightSettings.modes[0] {
                DatePicker("Dim at", selection: time(night.dimTime), displayedComponents: .hourAndMinute)
                DatePicker("Brighten at", selection: time(night.brightenTime), displayedComponents: .hourAndMinute)
            }
            if night.wrappedValue.dimming == NightSettings.modes[1] {
                LabeledContent("Today", value: sunSummary)
                LabeledContent("Location") {
                    HStack {
                        TextField("City", text: $place, prompt: Text("City or ZIP code")).labelsHidden().frame(width: 170).onSubmit(findPlace)
                        Button("Set", action: findPlace).disabled(place.isEmpty)
                    }
                }
                Text(placeStatus ?? String(format: "Using %.1f°, %.1f°. Only the approximate area is stored on the tracker.", night.wrappedValue.latitude, night.wrappedValue.longitude))
                    .font(.callout).foregroundStyle(.secondary)
            }
            level(night.wrappedValue.dimming == NightSettings.modes[2] ? "Brightness" : "Day brightness", night.dayBrightness)
            if night.wrappedValue.dimming != NightSettings.modes[2] { level("Night brightness", night.nightBrightness) }
        }
    }

    private func level(_ title: String, _ value: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding { Double(value.wrappedValue) } set: { value.wrappedValue = Int($0.rounded()) }, in: 1...100)
                Text("\(value.wrappedValue)%").monospacedDigit().frame(width: 42, alignment: .trailing)
            }.frame(maxWidth: 320)
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        let cal = Calendar.current
        return Binding {
            cal.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
        } set: { minutes.wrappedValue = cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) }
    }

    private var sunSummary: String {
        let s = SunTimes(latitude: night.wrappedValue.latitude, longitude: night.wrappedValue.longitude)
        let f = Date.FormatStyle.dateTime.hour().minute()
        guard let up = s.sunrise, let down = s.sunset else { return "The sun doesn't rise and set there today" }
        return "Brightens \(up.formatted(f)), dims \(down.formatted(f))"
    }

    private func findPlace() {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = place
        request.resultTypes = .address
        Task {
            guard let hit = try? await MKLocalSearch(request: request).start().mapItems.first else { placeStatus = "No match for “\(place)”"; return }
            // A tenth of a degree is within a minute of the right time, and doesn't pinpoint a home.
            night.wrappedValue.latitude = (hit.placemark.coordinate.latitude * 10).rounded() / 10
            night.wrappedValue.longitude = (hit.placemark.coordinate.longitude * 10).rounded() / 10
            placeStatus = "Set to \(hit.placemark.locality ?? hit.name ?? place)"
        }
    }
}
