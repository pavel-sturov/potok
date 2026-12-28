import SwiftUI

struct SidebarView: View {
    @Environment(TorrentStore.self) private var store

    var body: some View {
        let selection = Binding<LibraryFilter?>(get: { store.filter }, set: { if let f = $0 { store.filter = f } })
        List(selection: selection) {
            Section("Torrents") {
                ForEach(LibraryFilter.allCases) { f in
                    // The Problems row only exists while there are problems.
                    if f != .problems || (store.counts[f] ?? 0) > 0 || store.filter == f {
                        Label(f.title, systemImage: f.symbol)
                            .badge(store.counts[f] ?? 0)
                            .tag(f)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { SessionCard().padding(10) }
    }
}

/// Everything flowing through the app right now.
private struct SessionCard: View {
    @Environment(TorrentStore.self) private var store
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpeedGraph(history: store.history).frame(height: 44)
            HStack {
                RateLabel(direction: .down, rate: store.downloadRate)
                Spacer(minLength: 4)
                RateLabel(direction: .up, rate: store.uploadRate)
            }
            .font(.callout.weight(.medium))
            Button { openSettings() } label: {
                HStack(spacing: 6) {
                    Circle().fill(network.color).frame(width: 7, height: 7)
                    Text(network.text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.caption).foregroundStyle(.secondary).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(network.help)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private var network: (color: Color, text: LocalizedStringKey, help: LocalizedStringKey) {
        let s = store.stats
        if !store.isOnline { return (Theme.bad, "No internet", "Downloads continue once you are back online.") }
        if !store.isReady { return (.secondary, "Starting…", "") }
        if s.listenPort == 0 { return (Theme.bad, "Port is taken", "Another app uses this port. Pick a different one in Settings.") }
        if s.hasIncoming || s.portMapped { return (.green, "Connected · \(s.peers) peers", "Other peers can reach you. Speeds are at their best.") }
        return (.yellow, "Limited · \(s.peers) peers", "Incoming connections are blocked, so fewer peers can reach you.")
    }
}
