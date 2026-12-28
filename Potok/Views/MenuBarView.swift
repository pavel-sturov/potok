import SwiftUI

struct MenuBarLabel: View {
    let store: TorrentStore
    @AppStorage(Pref.menuBarSpeed) private var showSpeed = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: store.downloadRate > 0 ? "arrow.down.circle.fill" : "arrow.down.circle")
            if showSpeed, store.downloadRate > 0 { Text(Format.rate(store.downloadRate)) }
        }
        .accessibilityLabel(Text(verbatim: "Potok"))
    }
}

struct MenuBarView: View {
    @Environment(TorrentStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Pref.slowMode) private var slowMode = false

    var body: some View {
        let active = store.torrents.filter { [.downloading, .stalled, .metadata, .checking].contains($0.status) }
            .sorted { ($0.downloadRate, $0.addedTime) > ($1.downloadRate, $1.addedTime) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RateLabel(direction: .down, rate: store.downloadRate)
                Spacer()
                RateLabel(direction: .up, rate: store.uploadRate)
            }
            .font(.title3.weight(.semibold))
            SpeedGraph(history: store.history).frame(height: 48)
            if active.isEmpty {
                Text("Nothing is downloading").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8)
            } else {
                ForEach(active.prefix(5)) { t in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(t.displayName).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(t.eta.map(Format.duration) ?? Format.percent(t.progress)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        FlowBar(map: t.pieceMap, progress: t.progress, isUniform: t.status == .checking || t.pieceCount == 0, tint: t.tint)
                    }
                    .font(.callout)
                }
                if active.count > 5 { Text("\(active.count - 5) more").font(.callout).foregroundStyle(.secondary) }
            }
            Divider()
            HStack {
                Toggle("Slow Mode", isOn: $slowMode).toggleStyle(.switch).controlSize(.mini)
                Spacer()
                Button("Open Potok") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Button("Quit", systemImage: "power") { NSApp.terminate(nil) }.labelStyle(.iconOnly).help("Quit")
            }
        }
        .padding(16).frame(width: 320)
    }
}
