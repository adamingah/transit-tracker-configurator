import SwiftUI
import TrackerCore

struct RouteBadge: View {
    let style: RouteStyle
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(Color(style.color)).frame(width: 14, height: 14)
            Text(style.name)
        }
    }
}

/// Section footers in grouped forms are pushed to the right by default.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
}

struct AddButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { HStack(spacing: 5) { Image(systemName: "plus"); Text(title) } }
    }
}

struct RoutesPane: View {
    @Bindable var model: AppModel
    @State private var picking = false

    var body: some View {
        Form {
            if model.stopIDs.isEmpty {
                Section { Text("No stops yet. Add one to see live times.").foregroundStyle(.secondary) }
            }
            ForEach(model.stopIDs, id: \.self) { stop in
                Section(model.stopName(stop)) {
                    ForEach(model.draft.routeStops.filter { $0.stopID == stop }) { rs in
                        HStack {
                            RouteBadge(style: model.style(for: rs.routeID))
                            Spacer()
                            Button("Remove", systemImage: "minus.circle") { model.remove(routeID: rs.routeID, stopID: stop) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove this route")
                        }
                    }
                    LabeledContent("Travel time to stop") {
                        HStack(spacing: 6) {
                            Text(travelMinutes(stop).wrappedValue == 0 ? "Off" : "\(travelMinutes(stop).wrappedValue) min").monospacedDigit()
                            Stepper("Travel time to stop", value: travelMinutes(stop), in: 0...60).labelsHidden()
                        }
                    }
                    .help("Subtracted from every time, so the display shows when to leave")
                }
            }
            Section {
                AddButton(title: "Add Stops…") { picking = true }
            }
        }
        .sheet(isPresented: $picking) { StopPicker(model: model) }
    }

    private func travelMinutes(_ stop: String) -> Binding<Int> {
        Binding {
            -(model.draft.routeStops.first { $0.stopID == stop }?.offset ?? 0) / 60
        } set: { m in
            var list = model.draft.routeStops
            for i in list.indices where list[i].stopID == stop { list[i].offset = -m * 60 }
            model.draft.routeStops = list
        }
    }
}

struct DisplayPane: View {
    @Bindable var model: AppModel
    var body: some View {
        Form {
            Section {
                LabeledContent("Brightness") {
                    HStack {
                        Slider(value: $model.brightness, in: 0...1) { editing in if !editing { model.sendBrightness() } }
                        Text(model.brightness == 0 ? "Off" : "\(Int((model.brightness * 100).rounded()))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                    }.frame(maxWidth: 320)
                }
            } footer: { Footnote("Changes right away, until the next time night dimming turns on or off.") }
            Section("Times") {
                Picker("Count down to", selection: $model.draft.timeDisplay) { Text("Arrival").tag("arrival"); Text("Departure").tag("departure") }
                Picker("Time units", selection: $model.draft.timeUnits) { Text("Long (15min)").tag("long"); Text("Short (15m)").tag("short"); Text("None (15)").tag("none") }
            }
            Section("Trips") {
                Picker("Show", selection: $model.draft.listMode) { Text("All upcoming trips").tag("sequential"); Text("Next trip for each route").tag("nextPerRoute") }
                Picker("Long destinations", selection: $model.draft.scroll) { Text("Cut off").tag(false); Text("Scroll").tag(true) }
            }
            Section("Mounting") {
                Picker("Orientation", selection: $model.draft.orientation) {
                    Text("Automatic").tag("Auto-Detect"); Text("Normal").tag("0 degrees"); Text("Upside down").tag("180 degrees")
                }
            }
        }
    }
}

struct NamesPane: View {
    @Bindable var model: AppModel
    var body: some View {
        Form {
            Section("Header") {
                TextField("Header text", text: $model.draft.header, prompt: Text("None"))
                if !model.draft.header.isEmpty {
                    Text("The header takes the first line, so the third trip is pushed off the bottom.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Routes") {
                ForEach(model.routeIDs, id: \.self) { id in
                    HStack {
                        ColorPicker("Color", selection: color(id), supportsOpacity: false).labelsHidden()
                        TextField("Name", text: name(id)).labelsHidden()
                        Button("Use Default") { model.clearStyle(id) }.disabled(!model.draft.routeStyles.contains { $0.routeID == id })
                    }
                }
            }
            Section {
                ForEach($model.draft.abbreviations) { $a in
                    HStack {
                        TextField("Replace", text: $a.from, prompt: Text("Transit Center")).labelsHidden()
                        Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("with")
                        TextField("With", text: $a.to, prompt: Text("Nothing")).labelsHidden()
                        Button("Remove", systemImage: "minus.circle") { let id = a.id; model.draft.abbreviations.removeAll { $0.id == id } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                AddButton(title: "Add Abbreviation") { model.draft.abbreviations.append(Abbreviation(from: "", to: "")) }
            } header: { Text("Abbreviations") } footer: { Footnote("Shortens destinations so they fit.") }
            Section {
                TextField("Now", text: $model.draft.nowLabel)
                TextField("Minutes, long", text: $model.draft.minutesLong)
                TextField("Minutes, short", text: $model.draft.minutesShort)
                TextField("Hours", text: $model.draft.hoursShort)
            } header: { Text("Time labels") } footer: { Footnote("A space after a label leaves a small gap at the right edge.") }
        }
    }
    private func name(_ id: String) -> Binding<String> {
        Binding { model.style(for: id).name } set: { v in guard v != model.style(for: id).name else { return }; var s = model.style(for: id); s.name = v; model.setStyle(s) }
    }
    private func color(_ id: String) -> Binding<Color> {
        Binding { Color(model.style(for: id).color) } set: { v in
            guard let c = NSColor(v).usingColorSpace(.sRGB) else { return }
            let f = { (x: CGFloat) in UInt8((min(1, max(0, x)) * 255).rounded()) }
            var s = model.style(for: id); s.color = RGB(f(c.redComponent), f(c.greenComponent), f(c.blueComponent)); model.setStyle(s)
        }
    }
}

struct TrackerPane: View {
    @Bindable var model: AppModel
    @State private var confirmRestart = false
    var body: some View {
        Form {
            Section("Tracker") {
                LabeledContent("Address", value: model.host ?? "")
                LabeledContent("Firmware", value: model.firmware == "dev" ? "Custom build" : model.firmware ?? "Unknown")
                LabeledContent("Wi-Fi signal", value: model.signal ?? "Unknown")
                HStack {
                    Spacer()
                    if model.found.contains(where: { $0 != model.host }) {
                        Menu("Switch Tracker") {
                            ForEach(model.found.filter { $0 != model.host }, id: \.self) { h in Button(h) { Task { await model.connect(to: h) } } }
                        }.fixedSize().disabled(model.hasChanges)
                    }
                    Button("Restart Tracker…") { confirmRestart = true }.disabled(model.hasChanges)
                }
            }
            Section {
                TextField("Server address", text: $model.draft.baseURL)
                TextField("Feed code", text: $model.draft.feedCode, prompt: Text("None"))
            } header: { Text("Transit data") } footer: { Footnote("Only change these if you run your own Transit Tracker server.") }
        }
        .confirmationDialog("Restart the tracker?", isPresented: $confirmRestart) {
            Button("Restart") { model.restartTracker() }
        } message: { Text("It takes about 20 seconds to come back.") }
    }
}

extension Color {
    init(_ c: RGB) { self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255) }
}
