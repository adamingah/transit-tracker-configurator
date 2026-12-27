import SwiftUI
import TrackerCore

/// Puts the tracker on a Wi-Fi network over the USB cable.
struct WiFiSetup: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var networks: [WiFiNetwork] = []
    @State private var name = ""
    @State private var password = ""
    @State private var other = false
    @State private var status: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if other || networks.isEmpty {
                        TextField("Network name", text: $name)
                    } else {
                        Picker("Network", selection: $name) {
                            ForEach(networks) { Text($0.name).tag($0.name) }
                        }
                    }
                    if needsPassword { SecureField("Password", text: $password).onSubmit(join) }
                    if !networks.isEmpty { Toggle("Type another network's name", isOn: $other) }
                } header: { Text("Wi-Fi network") } footer: {
                    Footnote("The tracker needs a 2.4 GHz network. The password goes straight to the tracker over the cable and isn't kept by this app.")
                }
                if let status { Label(status, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
            .formStyle(.grouped).disabled(working)
            HStack {
                if working { ProgressView().controlSize(.small); Text("Joining… this can take 30 seconds").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Join", action: join).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(working || name.isEmpty || (needsPassword && password.count < 8 && !(other && password.isEmpty)))
            }.padding(16)
        }
        .frame(width: 460, height: 330)
        .task {
            networks = (try? await model.networks()) ?? []
            name = networks.first { $0.name == model.usbNetwork }?.name ?? networks.first?.name ?? ""
        }
        .onChange(of: other) { name = other ? "" : networks.first?.name ?? "" }
    }

    private var needsPassword: Bool { other || networks.first { $0.name == name }?.secured ?? true }

    private func join() {
        guard !working, !name.isEmpty else { return }
        working = true; status = nil
        Task {
            defer { working = false }
            do { try await model.join(name, password: password); password = ""; dismiss() } catch { status = error.localizedDescription }
        }
    }
}

/// The next few arrivals, in the menu bar.
struct ArrivalsMenu: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if !model.isConnected { Text("Not connected to a tracker") }
        else if model.arrivals.isEmpty { Text(model.menuFeed.hasReceived ? "Nothing running right now" : "Loading times…") }
        ForEach(Array(model.arrivals.enumerated()), id: \.offset) { _, a in Text("\(a.route)  \(a.destination)   \(a.time)") }
        if let alert = model.serviceAlert { Divider(); Text(alert.count > 70 ? alert.prefix(70) + "…" : alert) }
        Divider()
        Button("Open Transit Tracker") { openWindow(id: "main"); NSApp.activate() }
        Button("Quit") { NSApp.terminate(nil) }
    }
}
