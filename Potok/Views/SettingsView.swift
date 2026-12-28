import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Speed", systemImage: "gauge.with.dots.needle.67percent") { SpeedSettings() }
            Tab("Network", systemImage: "network") { NetworkSettings() }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralSettings: View {
    @AppStorage(Pref.downloadFolder) private var folder = ""
    @AppStorage(Pref.askOnAdd) private var askOnAdd = true
    @AppStorage(Pref.notify) private var notify = true
    @AppStorage(Pref.keepAwake) private var keepAwake = true
    @AppStorage(Pref.menuBar) private var menuBar = true
    @AppStorage(Pref.menuBarSpeed) private var menuBarSpeed = false

    var body: some View {
        @Bindable var language = AppLanguage.shared
        Form {
            Section {
                Picker("Language", selection: $language.choice) {
                    Text("System Default").tag(AppLanguage.Choice.system)
                    Divider()
                    ForEach(AppLanguage.Choice.allCases.filter { $0 != .system }, id: \.self) { choice in
                        Text(verbatim: choice.nativeName).tag(choice)
                    }
                }
                .onChange(of: language.choice) { Notifications.setUp() }
            }
            Section("Downloads") {
                LabeledContent("Save to") {
                    Button { if let url = FolderAccess.choose(message: "Choose where to save downloads") { FolderAccess.defaultFolder = url } } label: {
                        Label(URL(filePath: folder.isEmpty ? FolderAccess.downloads.plainPath : folder).lastPathComponent, systemImage: "folder.fill")
                    }
                }
                Toggle("Ask before adding a torrent", isOn: $askOnAdd)
                Toggle("Notify when a download finishes", isOn: $notify)
                Toggle("Keep the Mac awake while downloading", isOn: $keepAwake)
            }
            Section("Menu Bar") {
                Toggle("Show in the menu bar", isOn: $menuBar)
                Toggle("Show the download speed", isOn: $menuBarSpeed).disabled(!menuBar)
            }
            Section {
                LabeledContent("Magnet links") {
                    Text(DefaultHandler.name(for: URL(string: "magnet:?xt=urn:btih:0")!) ?? AppLanguage.shared.string("Not set"))
                }
            } footer: {
                // The sandbox forbids changing this from inside the app, so say how instead of failing.
                Text("The app that opens links from the browser. To open .torrent files in Potok, select one in Finder, press ⌘I and choose Potok under “Open with”.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

enum DefaultHandler {
    static func name(for url: URL) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: url).map { FileManager.default.displayName(atPath: $0.path) }
    }
}

private struct LimitField: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    var allowsUnlimited = true

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                if !allowsUnlimited || value > 0 {
                    TextField(title, value: $value, format: .number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                    Text("kB/s").foregroundStyle(.secondary)
                }
                if allowsUnlimited {
                    Toggle("Limit", isOn: Binding(get: { value > 0 }, set: { value = $0 ? 2000 : 0 })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
        }
    }
}

private struct SpeedSettings: View {
    @AppStorage(Pref.downloadLimit) private var down = 0
    @AppStorage(Pref.uploadLimit) private var up = 0
    @AppStorage(Pref.slowMode) private var slow = false
    @AppStorage(Pref.slowDownload) private var slowDown = 1000
    @AppStorage(Pref.slowUpload) private var slowUp = 200
    @AppStorage(Pref.activeDownloads) private var downloads = 5
    @AppStorage(Pref.activeSeeds) private var seeds = 10
    @AppStorage(Pref.ratioLimitOn) private var ratioOn = false
    @AppStorage(Pref.ratioLimit) private var ratio = 2.0

    var body: some View {
        Form {
            Section("Limits") {
                LimitField(title: "Limit download speed", value: $down)
                LimitField(title: "Limit upload speed", value: $up)
            }
            Section {
                Toggle("Slow Mode", isOn: $slow)
                LimitField(title: "Download speed", value: $slowDown, allowsUnlimited: false)
                LimitField(title: "Upload speed", value: $slowUp, allowsUnlimited: false)
            } footer: { Text("Slow Mode replaces the limits above. Turn it on from the toolbar when you need the bandwidth.").foregroundStyle(.secondary) }
            Section("Queue") {
                Stepper("Active downloads: \(downloads)", value: $downloads, in: 1...50)
                Stepper("Active seeds: \(seeds)", value: $seeds, in: 1...100)
            }
            Section("Seeding") {
                Toggle("Stop seeding at a ratio", isOn: $ratioOn)
                if ratioOn { Stepper("Ratio: \(Format.ratio(ratio))", value: $ratio, in: 0.25...20, step: 0.25) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct NetworkSettings: View {
    @Environment(TorrentStore.self) private var store
    @AppStorage(Pref.port) private var port = 0
    @AppStorage(Pref.portMapping) private var mapping = true
    @AppStorage(Pref.maxConnections) private var connections = 500
    @AppStorage(Pref.dht) private var dht = true
    @AppStorage(Pref.lsd) private var lsd = true
    @AppStorage(Pref.utp) private var utp = true
    @AppStorage(Pref.requireEncryption) private var encryption = false
    @AppStorage(Pref.anonymous) private var anonymous = false
    @AppStorage(Pref.extraTrackers) private var trackers = ""
    @State private var portText = ""

    var body: some View {
        let s = store.stats
        Form {
            Section("Connection") {
                LabeledContent("Port") {
                    HStack {
                        TextField("Port", text: $portText).labelsHidden().multilineTextAlignment(.trailing).frame(width: 70).onSubmit(commitPort)
                        Button("Random") { port = Int.random(in: 50_000...62_000); portText = "\(port)" }
                    }
                }
                LabeledContent("Reachable from outside") {
                    s.hasIncoming ? Text("Yes") : s.portMapped ? Text("Port is mapped") : Text("Not confirmed yet")
                }
                Toggle("Open the port on the router automatically", isOn: $mapping)
                Stepper("Connections: \(connections)", value: $connections, in: 50...2000, step: 50)
            }
            Section("Finding Peers") {
                Toggle("DHT, search without trackers", isOn: $dht)
                Toggle("Peers on the local network", isOn: $lsd)
                Toggle("µTP, yields to other traffic", isOn: $utp)
            }
            Section("Privacy") {
                Toggle("Only encrypted connections", isOn: $encryption)
                Toggle("Hide the client name from peers", isOn: $anonymous)
            }
            Section {
                TextEditor(text: $trackers).font(.callout.monospaced()).frame(height: 60)
            } header: { Text("Extra Trackers") } footer: {
                Text("Added to every new public torrent, one address per line.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { portText = "\(port)" }
        .onDisappear(perform: commitPort)
    }

    private func commitPort() {
        if let n = Int(portText), (1024...65_535).contains(n) { port = n } else { portText = "\(port)" }
    }
}
