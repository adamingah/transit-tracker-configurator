import SwiftUI
import TrackerCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With arrivals in the menu bar, closing the window leaves them running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !UserDefaults.standard.bool(forKey: "menuBar") }
}

@main
struct ConfiguratorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @AppStorage("menuBar") private var menuBar = false
    var body: some Scene {
        Window("Transit Tracker", id: "main") {
            ContentView(model: model).frame(minWidth: 780, minHeight: 600).task { model.start() }
        }
        .defaultSize(width: 940, height: 760)
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Send to Tracker") { Task { await model.send() } }.keyboardShortcut("s").disabled(!model.canSend)
                Button("Revert Changes") { model.revert() }.disabled(!model.hasChanges || model.isSending)
                Divider()
                Button("Reload from Tracker") { Task { await model.reload() } }.keyboardShortcut("r").disabled(!model.isConnected || model.hasChanges || model.isSending)
                Divider()
                Button("Back Up Settings…") { model.backUp() }.disabled(!model.isConnected || model.isSending)
                Button("Restore from Backup…") { model.restore() }.disabled(!model.isConnected || model.isSending)
            }
        }
        MenuBarExtra(isInserted: $menuBar) { ArrivalsMenu(model: model) } label: {
            Image(systemName: "tram.fill")
            if let next = model.arrivals.first { Text(next.minutes == 0 ? "Now" : "\(next.minutes) min") }
        }
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case routes = "Stops & Routes", display = "Display", night = "Night", names = "Names & Text", tracker = "Tracker"
    var id: Self { self }
    var symbol: String {
        switch self { case .routes: "tram"; case .display: "sun.max"; case .night: "moon.stars"; case .names: "textformat"; case .tracker: "wifi" }
    }
}

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var pane: Pane? = .routes
    @State private var askAddress = false
    @State private var address = ""

    /// Lines the preview up with the form below it, whose cards stop growing at 705 points wide.
    private static let inset: CGFloat = 22, contentWidth: CGFloat = 749

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { item in
                Label { Text(item.rawValue) } icon: {
                    Image(systemName: item.symbol).font(.system(size: 13)).frame(width: 20, height: 18)
                }
            }
                .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            if model.isConnected {
                VStack(spacing: 0) {
                    preview
                    Divider().padding(.horizontal, Self.inset).frame(maxWidth: Self.contentWidth)
                    Group {
                        switch pane ?? .routes {
                        case .routes: RoutesPane(model: model)
                        case .display: DisplayPane(model: model)
                        case .night: NightPane(model: model)
                        case .names: NamesPane(model: model)
                        case .tracker: TrackerPane(model: model)
                        }
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: Self.contentWidth)
                    .disabled(model.isSending)
                }
            } else {
                connectionScreen
            }
        }
        // The system draws the title bar's own edge a few points off the sidebar's, so let them share one background.
        .toolbarBackground(.hidden, for: .windowToolbar)
        .navigationTitle(model.trackerName)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.isSending { ProgressView().controlSize(.small) }
                Button("Revert") { model.revert() }.disabled(!model.hasChanges || model.isSending)
                Button("Send to Tracker") { Task { await model.send() } }
                    .buttonStyle(.borderedProminent).disabled(!model.canSend)
                    .help("Save these settings on the tracker")
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: { Text(model.alert ?? "") }
        .alert("Connect by address", isPresented: $askAddress) {
            TextField("192.168.1.50", text: $address)
            Button("Connect") { let a = address.trimmingCharacters(in: .whitespaces); if !a.isEmpty { Task { await model.connect(to: a) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Press both buttons on the tracker at once to show its IP address.") }
    }

    private var subtitle: String {
        if model.isSending { return "Sending…" }
        if let n = model.notice { return n }
        switch model.connection {
        case .searching: return "Looking for trackers"
        case .connecting: return "Connecting…"
        case .failed: return "Not connected"
        case .connected: return model.isUpdating ? "Updating firmware…" : model.hasChanges ? "Unsent changes" : model.usb != nil ? "Connected over USB" : "Connected"
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelView(content: model.panel, settings: model.previewSettings, brightness: model.brightness, fps: model.previewFPS).padding(10).background(Color(red: 0.02, green: 0.02, blue: 0.02), in: .rect(cornerRadius: 8))
            HStack(spacing: 10) {
                Text(previewCaption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if model.showNight, model.draft.night != nil {
                    Button("Show on Tracker") { model.previewNightScene() }
                        .help("Shows this scene on the display for 30 seconds, without saving it")
                }
                Picker("Preview", selection: $model.showNight) { Text("Live").tag(false); Text("Night scene").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            ForEach(model.draft.problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
        }
        .font(.callout).padding(.horizontal, Self.inset).padding(.top, 6).padding(.bottom, 14).frame(maxWidth: Self.contentWidth)
    }

    private var previewCaption: String {
        if model.showNight && model.draft.night == nil { return "\(NightScene.names[model.tonight]), preview only" }
        if model.showNight, let h = model.holiday, h != model.tonight { return "\(NightScene.names[model.tonight]). Tonight the tracker uses \(NightScene.names[h])." }
        if model.showNight { return "\(NightScene.names[model.tonight]), shown when nothing is running" }
        if model.usb != nil, model.usbNetwork == nil { return "Live times for your routes. The tracker can't show them until it's on Wi-Fi." }
        if model.brightness == 0 { return "The display is turned off" }
        if !model.feed.isOpen { return "Connecting to live times…" }
        if model.editing != model.draft.activeProfile() { return "Preview of \(model.profileName ?? "Everyday"), not in use right now" }
        return model.hasChanges ? "Preview of your changes with live times" : "What your tracker is showing now"
    }

    @ViewBuilder private var connectionScreen: some View {
        ContentUnavailableView {
            switch model.connection {
            case .failed: Label("Can't reach \(model.trackerName)", systemImage: "wifi.exclamationmark")
            case .connecting: Label("Connecting to \(model.trackerName)", systemImage: model.usb == nil ? "wifi" : "cable.connector")
            default: Label("Looking for your tracker", systemImage: "wifi")
            }
        } description: {
            if case .failed(let why) = model.connection { Text(why) }
            else if model.connection == .searching { Text("Your Mac and the tracker need to be on the same Wi-Fi network. If macOS asks, allow access to devices on your local network. If it isn't on Wi-Fi, connect it to this Mac with a USB cable.") }
        } actions: {
            ForEach(model.found.filter { $0 != model.host || model.connection != .connecting }, id: \.self) { h in
                Button(h.replacingOccurrences(of: ".local", with: "")) { Task { await model.connect(to: h) } }
            }
            if case .failed = model.connection { Button("Try Again") { Task { if let h = model.host { await model.connect(to: h) } else { await model.reload() } } } }
            ForEach(model.usbPorts, id: \.self) { p in
                Button("Connect over USB", systemImage: "cable.connector") { Task { await model.connectUSB(p) } }.disabled(model.usb != nil && model.connection == .connecting)
            }
            if model.usb != nil { Button("Use Wi-Fi Instead") { Task { await model.leaveUSB() } } }
            Button("Enter Address…") { askAddress = true }
        }
    }
}
