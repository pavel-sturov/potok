import SwiftUI

struct LibraryView: View {
    @Environment(TorrentStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Group {
            if store.torrents.isEmpty {
                WelcomeView()
            } else if store.visible.isEmpty {
                if store.search.isEmpty { ContentUnavailableView("Nothing here", systemImage: store.filter.symbol) }
                else { ContentUnavailableView.search(text: store.search) }
            } else {
                List(store.visible, selection: $store.selection) { TorrentRow(torrent: $0) }
                    .listStyle(.inset)
                    .contextMenu(forSelectionType: String.self) { ids in
                        TorrentMenu(torrents: ids.compactMap { store[$0] })
                    } primaryAction: { ids in
                        if let t = ids.first.flatMap({ store[$0] }) { store.open(t) }
                    }
                    .onDeleteCommand { store.removalCandidates = store.selected }
                    .onKeyPress(.space) { store.toggle(store.selected); return store.selection.isEmpty ? .ignored : .handled }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(Text(store.filter.title))
        .navigationSubtitle(subtitle)
    }

    private var subtitle: Text {
        store.downloadRate > 0 || store.uploadRate > 0
            ? Text(verbatim: "↓ \(Format.rate(store.downloadRate))   ↑ \(Format.rate(store.uploadRate))")
            : Text("\(store.visible.count) torrents")
    }
}

struct TorrentRow: View {
    @Environment(TorrentStore.self) private var store
    @State private var isHovered = false
    let torrent: Torrent

    var body: some View {
        let t = torrent
        HStack(spacing: 12) {
            Button { store.toggle([t]) } label: { KindIcon(torrent: t, showsAction: isHovered) }
                .buttonStyle(PressStyle())
                .help(t.isRunning ? Text("Pause") : Text("Resume"))
                .accessibilityLabel(t.isRunning ? Text("Pause") : Text("Resume"))
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(t.displayName).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    rates.font(.callout)
                }
                // A finished torrent needs no bar; leaving it out makes the active ones stand out.
                if !t.isComplete {
                    FlowBar(map: t.pieceMap, progress: t.progress, isUniform: t.status == .checking || t.pieceCount == 0, tint: t.tint)
                }
                HStack(spacing: 6) {
                    RowDetail(torrent: t).lineLimit(1)
                    Spacer(minLength: 8)
                    if !t.isComplete, t.hasMetadata { Text(Format.percent(t.progress)).monospacedDigit() }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder private var rates: some View {
        if torrent.downloadRate > 0 { RateLabel(direction: .down, rate: torrent.downloadRate) }
        if torrent.uploadRate > 0 { RateLabel(direction: .up, rate: torrent.uploadRate) }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 1), value: configuration.isPressed)
    }
}

/// What the torrent contains; under the pointer it turns into the pause/resume button.
private struct KindIcon: View {
    let torrent: Torrent
    let showsAction: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(torrent.tint)
            .contentTransition(.symbolEffect(.replace.downUp.byLayer, options: .speed(2)))
            .animation(.default, value: symbol)
            .frame(width: 38, height: 38)
            .background(torrent.tint.opacity(showsAction ? 0.22 : 0.13), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
    }

    private var symbol: String {
        if showsAction { return torrent.isRunning ? "pause.fill" : "play.fill" }
        if case .error = torrent.status { return "exclamationmark.triangle.fill" }
        return torrent.kind.symbol
    }
}

/// The one line that says what is going on, chosen by state.
private struct RowDetail: View {
    let torrent: Torrent

    var body: some View {
        let t = torrent
        switch t.status {
        case .error(let message):
            Text(message).foregroundStyle(Theme.bad)
        case .moving:
            Text("Moving files…")
        case .checking:
            Text("Checking files…")
        case .metadata:
            t.connectedPeers > 0 ? Text("Getting the file list from \(t.connectedPeers) peers") : Text("Looking for peers…")
        case .downloading:
            if let eta = t.eta { Text("\(sizes) · \(Format.duration(eta)) left · \(t.connectedPeers) peers") }
            else { Text("\(sizes) · \(t.connectedPeers) peers") }
        case .stalled:
            t.connectedPeers > 0 ? Text("\(sizes) · waiting for \(t.connectedPeers) peers") : Text("\(sizes) · looking for peers…")
        case .queued:
            Text("\(sizes) · in the queue")
        case .paused:
            Text("\(sizes) · paused")
        case .seeding:
            Text("\(Format.bytes(t.bytesWanted)) · ratio \(Format.ratio(t.ratio)) · \(t.connectedPeers) peers")
        case .completed:
            Text("\(Format.bytes(t.bytesWanted)) · ratio \(Format.ratio(t.ratio))")
        }
    }

    private var sizes: String {
        guard torrent.hasMetadata else { return "—" }
        return AppLanguage.shared.string("\(Format.bytes(torrent.bytesDone)) of \(Format.bytes(torrent.bytesWanted))")
    }
}

struct TorrentMenu: View {
    @Environment(TorrentStore.self) private var store
    let torrents: [Torrent]

    var body: some View {
        if torrents.isEmpty {
            Button("Open Torrent…", systemImage: "folder") { OpenPanel.run(store) }
            Button("Add Link…", systemImage: "link") { store.isEnteringLink = true }
        } else {
            let ids = torrents.map(\.id), running = torrents.contains(where: \.isRunning)
            Button(running ? "Pause" : "Resume", systemImage: running ? "pause" : "play") { store.toggle(torrents) }
            if torrents.contains(where: { $0.status == .queued }) {
                Button("Start Now", systemImage: "bolt") { store.engine.forceStart(ids) }
            }
            Divider()
            if torrents.count == 1, torrents[0].isComplete { Button("Open", systemImage: "arrow.up.forward.app") { store.open(torrents[0]) } }
            Button("Show in Finder", systemImage: "folder") { store.reveal(torrents) }
            Button("Copy Magnet Link", systemImage: "link") { store.copyMagnets(torrents) }
            Divider()
            Toggle("Download in Order", systemImage: "text.line.first.and.arrowtriangle.forward", isOn: Binding(
                get: { torrents.allSatisfy(\.isSequential) }, set: { store.engine.setSequential($0, keys: ids) }))
            Menu("Speed Limit", systemImage: "gauge.with.dots.needle.33percent") {
                ForEach([0, 500, 1000, 5000, 10_000], id: \.self) { kb in
                    Toggle(isOn: Binding(get: { torrents.allSatisfy { $0.downloadLimit == kb * 1000 } },
                                         set: { _ in for t in torrents { store.engine.setDownloadLimit(kb * 1000, uploadLimit: t.uploadLimit, keys: [t.id]) } })) {
                        kb == 0 ? Text("No Limit") : Text(Format.rate(kb * 1000))
                    }
                }
            }
            Menu("Queue", systemImage: "list.number") {
                Button("Move to Top") { store.engine.moveInQueue(ids, toTop: true) }
                Button("Move to Bottom") { store.engine.moveInQueue(ids, toTop: false) }
            }
            Divider()
            Button("Find More Peers", systemImage: "antenna.radiowaves.left.and.right") { store.engine.reannounce(ids) }
            Button("Verify Files", systemImage: "checkmark.shield") { store.engine.recheck(ids) }
            if torrents.count == 1 { Button("Move Files…", systemImage: "folder.badge.gearshape") { store.moveFiles(torrents[0]) } }
            Divider()
            Button("Remove…", systemImage: "trash", role: .destructive) { store.removalCandidates = torrents }
        }
    }
}

struct WelcomeView: View {
    @Environment(TorrentStore.self) private var store

    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Drop a torrent here").font(.system(size: 26, weight: .bold)).tracking(-0.4)
                Text("Or press ⌘V with a magnet link on the clipboard.").font(.title3).foregroundStyle(.secondary)
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button { store.isEnteringLink = true } label: { Label("Add Link…", systemImage: "link").foregroundStyle(.white).padding(.horizontal, 6) }
                        .buttonStyle(.glassProminent)
                    Button { OpenPanel.run(store) } label: { Label("Open Torrent…", systemImage: "folder").padding(.horizontal, 6) }
                        .buttonStyle(.glass)
                }
                .controlSize(.large)
            }
        }
        .multilineTextAlignment(.center)
        .padding(40)
    }
}
