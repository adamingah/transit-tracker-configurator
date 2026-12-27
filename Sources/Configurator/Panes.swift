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
            if model.draft.extras != nil { profilePicker }
            if model.stopIDs.isEmpty {
                Section { Text("No stops yet. Add one to see live times.").foregroundStyle(.secondary) }
            }
            ForEach(model.stopIDs, id: \.self) { stop in
                Section(model.stopName(stop)) {
                    ForEach(model.stops.filter { $0.stopID == stop }) { rs in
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

    private static let days = [1, 2, 3, 4, 5, 6, 0]

    @ViewBuilder private var profilePicker: some View {
        let profiles = model.draft.extras?.profiles ?? []
        Section {
            LabeledContent("Routes for") {
                HStack {
                    if !profiles.isEmpty {
                        Picker("Routes for", selection: $model.editing) {
                            Text("Everyday").tag(Int?.none)
                            ForEach(profiles.indices, id: \.self) { i in Text(profiles[i].name.isEmpty ? "Unnamed" : profiles[i].name).tag(Int?.some(i)) }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    } else { Text("Every day").foregroundStyle(.secondary) }
                    if profiles.count < ExtraSettings.maxProfiles { AddButton(title: "Add Profile") { model.addProfile() } }
                }
            }
            if let i = model.editing, i < profiles.count {
                TextField("Name", text: profile(i).name)
                LabeledContent("Days") {
                    HStack(spacing: 4) {
                        ForEach(Self.days, id: \.self) { d in
                            Toggle(Calendar.current.shortWeekdaySymbols[d], isOn: Binding { profile(i).wrappedValue.days.contains(d) } set: { on in
                                if on { profile(i).wrappedValue.days.insert(d) } else { profile(i).wrappedValue.days.remove(d) }
                            }).toggleStyle(.button).controlSize(.small)
                        }
                    }
                }
                Toggle("All day", isOn: Binding { profile(i).wrappedValue.start == 0 && profile(i).wrappedValue.end == 1440 } set: { on in
                    profile(i).wrappedValue.start = on ? 0 : 420; profile(i).wrappedValue.end = on ? 1440 : 600
                })
                if !(profiles[i].start == 0 && profiles[i].end == 1440) {
                    DatePicker("From", selection: clock(profile(i).start), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: clock(profile(i).end), displayedComponents: .hourAndMinute)
                }
                HStack { Spacer(); Button("Delete Profile", role: .destructive) { model.deleteProfile() } }
            }
        } footer: {
            if !profiles.isEmpty { Footnote("The tracker switches by itself. Outside a profile's hours it shows the Everyday routes, and if two overlap, the first one is used.") }
        }
    }

    private func profile(_ i: Int) -> Binding<RouteProfile> {
        Binding { model.draft.extras.flatMap { i < $0.profiles.count ? $0.profiles[i] : nil } ?? RouteProfile() } set: { p in
            guard let x = model.draft.extras, i < x.profiles.count else { return }
            model.draft.extras!.profiles[i] = p
        }
    }

    private func travelMinutes(_ stop: String) -> Binding<Int> {
        Binding {
            -(model.stops.first { $0.stopID == stop }?.offset ?? 0) / 60
        } set: { m in
            var list = model.stops
            for i in list.indices where list[i].stopID == stop { list[i].offset = -m * 60 }
            model.stops = list
        }
    }
}

/// Shows minutes after midnight as a time of day.
@MainActor func clock(_ minutes: Binding<Int>) -> Binding<Date> {
    let cal = Calendar.current
    return Binding {
        cal.date(bySettingHour: minutes.wrappedValue / 60 % 24, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
    } set: { minutes.wrappedValue = cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) }
}

struct DisplayPane: View {
    @Bindable var model: AppModel
    var body: some View {
        Form {
            if model.usb == nil { Section {
                LabeledContent("Brightness") {
                    HStack {
                        Slider(value: $model.brightness, in: 0...1) { editing in if !editing { model.sendBrightness() } }
                        Text(model.brightness == 0 ? "Off" : "\(Int((model.brightness * 100).rounded()))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                    }.frame(maxWidth: 320)
                }
            } footer: { Footnote("Changes right away, until the next time night dimming turns on or off.") } }
            if model.draft.extras != nil { alerts }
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

extension DisplayPane {
    private var extras: Binding<ExtraSettings> { Binding { model.draft.extras ?? ExtraSettings() } set: { model.draft.extras = $0 } }

    fileprivate var alerts: some View {
        Section {
            LabeledContent("Time to leave") {
                HStack(spacing: 6) {
                    Text(extras.wrappedValue.leaveAlert == 0 ? "Off" : "\(extras.wrappedValue.leaveAlert) min or less").monospacedDigit()
                    Stepper("Time to leave", value: extras.leaveAlert, in: 0...30).labelsHidden()
                }
            }
            Toggle("Show service alerts", isOn: extras.serviceAlerts)
            if extras.wrappedValue.serviceAlerts, model.usb == nil {
                LabeledContent("Current alert") { Text(model.serviceAlert ?? "None").foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
            }
        } header: { Text("Alerts") } footer: {
            Footnote("Trips turn amber when it's time to go, after subtracting the travel time set for the stop. Service alerts cover Sound Transit and King County Metro, and scroll along the bottom line.")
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
    @State private var confirmUpdate = false
    @State private var settingUpWiFi = false
    @AppStorage("menuBar") private var menuBar = false
    var body: some View {
        Form {
            Section("Tracker") {
                if model.usb != nil {
                    LabeledContent("Connection", value: "USB")
                    LabeledContent("Wi-Fi network", value: model.usbNetwork ?? "Not connected")
                } else {
                    LabeledContent("Address", value: model.host ?? "")
                    LabeledContent("Wi-Fi signal", value: model.signal ?? "Unknown")
                }
                HStack {
                    Spacer()
                    if model.usb != nil {
                        Button("Set Up Wi-Fi…") { settingUpWiFi = true }
                        Button("Use Wi-Fi Instead") { Task { await model.leaveUSB(to: model.usbNetwork == nil ? nil : model.usbName.map { $0 + ".local" }) } }.disabled(model.hasChanges)
                    } else if let port = model.usbPorts.first {
                        Button("Connect over USB") { Task { await model.connectUSB(port) } }.disabled(model.hasChanges)
                    }
                    if model.usb == nil, model.found.contains(where: { $0 != model.host }) {
                        Menu("Switch Tracker") {
                            ForEach(model.found.filter { $0 != model.host }, id: \.self) { h in Button(h) { Task { await model.connect(to: h) } } }
                        }.fixedSize().disabled(model.hasChanges)
                    }
                    Button("Restart Tracker…") { confirmRestart = true }.disabled(model.hasChanges)
                }
            }
            Section {
                LabeledContent("Version", value: model.firmware == "dev" ? "Custom build" : model.firmware ?? "Unknown")
                if model.draft.extras != nil, model.usb == nil {
                    LabeledContent("Updates") {
                        if model.isUpdating { ProgressView().controlSize(.small) }
                        else if model.update.isAvailable { Button("Install Version \(model.update.latest)…") { confirmUpdate = true }.disabled(model.hasChanges) }
                        else { Text(model.update.isChecked ? "Up to date" : "Not checked yet").foregroundStyle(.secondary) }
                    }
                    if let auto = model.autoUpdate { Toggle("Install updates automatically", isOn: Binding { auto } set: { model.setAutoUpdate($0) }) }
                }
            } header: { Text("Firmware") } footer: {
                if model.draft.extras == nil { Footnote("Profiles, alerts, holiday scenes and updates from this app need version 2 of the night firmware.") }
            }
            Section {
                HStack { Spacer(); Button("Back Up…") { model.backUp() }; Button("Restore…") { model.restore() } }
            } header: { Text("Backup") } footer: { Footnote("Saves every setting to a file, except the Wi-Fi password. A restored backup shows up as changes you can look over before sending.") }
            Section("Menu bar") { Toggle("Show the next arrivals in the menu bar", isOn: $menuBar) }
            Section {
                TextField("Server address", text: $model.draft.baseURL)
                TextField("Feed code", text: $model.draft.feedCode, prompt: Text("None"))
            } header: { Text("Transit data") } footer: { Footnote("Only change these if you run your own Transit Tracker server.") }
        }
        .confirmationDialog("Restart the tracker?", isPresented: $confirmRestart) {
            Button("Restart") { model.restartTracker() }
        } message: { Text("It takes about 20 seconds to come back.") }
        .confirmationDialog("Install firmware version \(model.update.latest)?", isPresented: $confirmUpdate) {
            Button("Install") { model.installUpdate() }
        } message: { Text("The tracker downloads it over Wi-Fi and restarts. Your settings are kept. Leave it plugged in until it's done.") }
        .sheet(isPresented: $settingUpWiFi) { WiFiSetup(model: model) }
    }
}

extension Color {
    init(_ c: RGB) { self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255) }
}
