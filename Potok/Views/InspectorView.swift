import SwiftUI

struct InspectorView: View {
    @Environment(TorrentStore.self) private var store

    var body: some View {
        let selected = store.selected
        Group {
            if selected.count == 1 { TorrentInspector(torrent: selected[0]).id(selected[0].id) }
            else if selected.count > 1 { SelectionSummary(torrents: selected) }
            else {
                Text("Select a torrent to see its details.").font(.callout).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center).padding(30)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SelectionSummary: View {
    let torrents: [Torrent]

    var body: some View {
        ContentUnavailableView {
            Label("\(torrents.count) torrents", systemImage: "square.stack")
        } description: {
            Text("\(Format.bytes(torrents.reduce(0) { $0 + $1.bytesDone })) of \(Format.bytes(torrents.reduce(0) { $0 + $1.bytesWanted }))")
        }
    }
}

private struct TorrentInspector: View {
    enum Tab: String { case overview, files, peers, trackers }
    @Environment(TorrentStore.self) private var store
    /// Remembered, so browsing through torrents keeps the same section open.
    @AppStorage("inspectorTab") private var tab = Tab.overview
    @State private var details: EngineDetails?
    @State private var freeSpace: Int64?
    @State private var files: [FileNode] = []
    let torrent: Torrent

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) {
                Text("Overview").tag(Tab.overview)
                Text("Files").tag(Tab.files)
                Text("Peers").tag(Tab.peers)
                Text("Trackers").tag(Tab.trackers)
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).padding(.vertical, 10)

            switch tab {
            case .overview: OverviewTab(torrent: torrent, details: details, freeSpace: freeSpace)
            case .files: FilesTab(torrent: torrent, tree: files, details: details)
            case .peers: PeersTab(peers: details?.peers ?? [])
            case .trackers: TrackersTab(torrent: torrent, trackers: details?.trackers ?? [])
            }
        }
        // Only what is on screen gets fetched, and only while it is on screen.
        .task(id: tab == .overview && !torrent.isComplete ? torrent.savePath : nil) {
            freeSpace = nil
            guard tab == .overview, !torrent.isComplete else { return }
            while !Task.isCancelled {
                if NSApp.occlusionState.contains(.visible) {
                    let available = await FolderAccess.freeSpace(at: torrent.savePath)
                    if !Task.isCancelled { freeSpace = available }
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .task(id: tab) {
            while !Task.isCancelled {
                if NSApp.occlusionState.contains(.visible) { fetch() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func fetch() {
        let sections: DetailSections = switch tab {
        case .overview: torrent.isComplete ? [.trackers] : [.pieces, .trackers]
        case .files: .files
        case .peers: .peers
        case .trackers: .trackers
        }
        store.engine.fetchDetails(torrent.id, sections: sections, cellCount: PieceGrid.maxCells) { details = $0 }
        if tab == .files, files.isEmpty, torrent.hasMetadata { store.engine.fetchFiles(torrent.id) { files = FileNode.build($0) } }
    }
}

// MARK: - Overview

private struct OverviewTab: View {
    @Environment(TorrentStore.self) private var store
    let torrent: Torrent
    let details: EngineDetails?
    let freeSpace: Int64?

    var body: some View {
        let t = torrent
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.displayName).font(.headline).lineLimit(3).textSelection(.enabled)
                    // No numericText transition: this changes every second, and SwiftUI draws the
                    // blurred in-between frames on the CPU.
                    Text(verbatim: headline).font(.system(size: 30, weight: .bold, design: .rounded)).tracking(-0.5).monospacedDigit()
                    if let eta = t.eta { Text("\(Format.duration(eta)) left").foregroundStyle(.secondary).monospacedDigit() }
                }
                if !t.history.isIdle { SpeedGraph(history: t.history).frame(height: 76) }

                VStack(alignment: .leading, spacing: 8) { ForEach(findings) { FindingCard(finding: $0, act: act) } }

                if !t.isComplete, let cells = details?.cells, !cells.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Pieces")
                        PieceGrid(cells: cells)
                        HStack(spacing: 12) {
                            LegendDot(color: Theme.down, "Done")
                            LegendDot(color: Theme.up, "In progress")
                            LegendDot(color: .secondary.opacity(0.35), "Waiting")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Details")
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                        if t.hasMetadata { StatRow("Downloaded", "\(Format.bytes(t.bytesDone)) / \(Format.bytes(t.bytesWanted))") }
                        StatRow("Uploaded", "\(Format.bytes(t.allTimeUpload)) (\(Format.ratio(t.ratio)))")
                        StatRow("Seeds", swarm(t.connectedSeeds, t.swarmSeeds))
                        StatRow("Peers", swarm(t.connectedPeers - t.connectedSeeds, t.swarmPeers))
                        if t.hasMetadata, !t.isComplete, t.availability >= 0 { StatRow("Copies online", Format.ratio(t.availability)) }
                        if t.pieceLength > 0 { StatRow("Pieces", "\(t.pieceCount) × \(Format.binary(t.pieceLength))") }
                        StatRow("Added", Format.date(t.addedTime))
                        if t.completedTime > 0 { StatRow("Finished", Format.date(t.completedTime)) }
                        StatRow("Folder", (t.savePath as NSString).lastPathComponent)
                        if t.isPrivate { StatRow("Access", AppLanguage.shared.string("Private torrent")) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var headline: String {
        let t = torrent
        if t.downloadRate > 0 { return Format.rate(t.downloadRate) }
        if t.isComplete, t.uploadRate > 0 { return "↑ " + Format.rate(t.uploadRate) }
        return Format.percent(t.progress)
    }

    private func swarm(_ connected: Int, _ total: Int) -> String {
        total >= 0 ? AppLanguage.shared.string("\(connected) of \(max(total, connected))") : "\(connected)"
    }

    private var findings: [Finding] {
        let t = torrent, s = store.stats
        return Diagnosis.run(.init(
            status: t.status, downloadRate: t.downloadRate, connectedPeers: t.connectedPeers, connectedSeeds: t.connectedSeeds,
            knownPeers: t.knownPeers, swarmSeeds: t.swarmSeeds, availability: t.availability, progress: t.progress,
            remaining: t.remaining, isPrivate: t.isPrivate, trackers: .init(details?.trackers ?? []), freeSpace: freeSpace,
            isOnline: store.isOnline, dhtEnabled: Pref.store.bool(forKey: Pref.dht), dhtNodes: s.dhtNodes,
            isListening: s.listenPort != 0, isReachable: s.hasIncoming || s.portMapped,
            downloadLimit: effectiveLimit, activeDownloads: Pref.store.integer(forKey: Pref.activeDownloads),
            secondsRunning: t.runningSince.map { Int(Date.now.timeIntervalSince($0)) } ?? 0))
    }

    private var effectiveLimit: Int {
        let global = Pref.config.downloadLimit, own = torrent.downloadLimit
        return own > 0 && global > 0 ? min(own, global) : max(own, global)
    }

    private func act(_ action: Finding.Action) {
        let id = [torrent.id]
        switch action {
        case .resume, .retry: store.engine.resume(id)
        case .startNow: store.engine.forceStart(id)
        case .chooseFolder: store.moveFiles(torrent)
        case .reannounce: store.engine.reannounce(id)
        case .addTrackers: TrackerPrompt.run(store, torrent)
        case .liftLimit:
            if torrent.downloadLimit > 0 { store.engine.setDownloadLimit(0, uploadLimit: torrent.uploadLimit, keys: id) }
            if Pref.store.bool(forKey: Pref.slowMode) { Pref.store.set(false, forKey: Pref.slowMode) }
            else { Pref.store.set(0, forKey: Pref.downloadLimit) }
        case .networkSettings: break // handled by the card, which can open Settings
        }
    }
}

private struct FindingCard: View {
    @Environment(\.openSettings) private var openSettings
    let finding: Finding
    let act: (Finding.Action) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 14, weight: .semibold)).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(AppLanguage.shared.string(finding.title)).font(.callout.weight(.semibold))
                Text(AppLanguage.shared.string(finding.detail)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let action = finding.action {
                    Button(label(action)) { action == .networkSettings ? openSettings() : act(action) }
                        .controlSize(.small).padding(.top, 5)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(finding.severity >= .warning ? 0.12 : 0.08), in: .rect(cornerRadius: 12))
    }

    private var color: Color {
        switch finding.severity {
        case .blocker: Theme.bad
        case .warning: Theme.up
        case .info: .secondary
        case .good: Theme.down
        }
    }

    private var symbol: String {
        switch finding.severity {
        case .blocker: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        case .good: "checkmark.circle.fill"
        }
    }

    private func label(_ a: Finding.Action) -> LocalizedStringKey {
        switch a {
        case .resume: "Resume"
        case .startNow: "Start Now"
        case .retry: "Try Again"
        case .chooseFolder: "Choose Folder…"
        case .reannounce: "Find More Peers"
        case .addTrackers: "Add Trackers…"
        case .liftLimit: "Remove Limit"
        case .networkSettings: "Network Settings…"
        }
    }
}

private struct SectionTitle: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }
    var body: some View { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
}

private struct LegendDot: View {
    let color: Color, label: LocalizedStringKey
    init(color: Color, _ label: LocalizedStringKey) { (self.color, self.label) = (color, label) }
    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct StatRow: View {
    let label: LocalizedStringKey, value: String
    init(_ label: LocalizedStringKey, _ value: String) { (self.label, self.value) = (label, value) }
    var body: some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            Text(verbatim: value).monospacedDigit().textSelection(.enabled).lineLimit(2)
        }
        .font(.callout)
    }
}

// MARK: - Files

private struct FilesTab: View {
    @Environment(TorrentStore.self) private var store
    let torrent: Torrent
    let tree: [FileNode]
    let details: EngineDetails?

    var body: some View {
        if tree.isEmpty {
            ContentUnavailableView("No files yet", systemImage: "doc.questionmark", description: Text("The list appears once a peer sends it."))
        } else {
            let progress = details?.fileProgress.int64s ?? [], priorities = details.map { [UInt8]($0.filePriorities) } ?? []
            List(tree, children: \.children) { node in
                let done = node.files.reduce(Int64(0)) { $0 + (progress.indices.contains($1) ? progress[$1] : 0) }
                let wanted = Set(node.files.filter { !priorities.indices.contains($0) || priorities[$0] > 0 })
                HStack(spacing: 8) {
                    CheckButton(state: .init(node.files, in: wanted)) { set($0 ? 4 : 0, node) }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(node.name).lineLimit(1).truncationMode(.middle)
                            if node.files.contains(where: { priorities.indices.contains($0) && priorities[$0] > 4 }) {
                                Image(systemName: "chevron.up.2").font(.caption2.bold()).foregroundStyle(Theme.up).help("High priority")
                            }
                        }
                        HStack(spacing: 6) {
                            FlowBar(map: Data(), progress: node.size > 0 ? min(Double(done) / Double(node.size), 1) : 1, isUniform: true, tint: Theme.down)
                            Text(Format.bytes(node.size)).font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    .opacity(wanted.isEmpty ? 0.5 : 1)
                }
                .padding(.vertical, 2)
                .contextMenu {
                    Button("High Priority", systemImage: "chevron.up.2") { set(7, node) }
                    Button("Normal Priority", systemImage: "equal") { set(4, node) }
                    Button("Skip", systemImage: "nosign") { set(0, node) }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func set(_ priority: Int, _ node: FileNode) {
        store.engine.setPriority(priority, files: IndexSet(node.files), key: torrent.id)
    }
}

private extension Data {
    var int64s: [Int64] { withUnsafeBytes { Array($0.bindMemory(to: Int64.self)) } }
}

// MARK: - Peers

private struct PeersTab: View {
    let peers: [EnginePeer]

    var body: some View {
        if peers.isEmpty {
            ContentUnavailableView("No peers", systemImage: "person.2.slash", description: Text("Nobody is connected right now."))
        } else {
            let sorted = peers.sorted { ($0.downloadRate + $0.uploadRate, $0.progress, $0.address) > ($1.downloadRate + $1.uploadRate, $1.progress, $1.address) }
            List(sorted, id: \.address) { p in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: p.address).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        if p.isEncrypted { Image(systemName: "lock.fill").imageScale(.small).foregroundStyle(.tertiary).help("Encrypted") }
                        Spacer(minLength: 4)
                        if p.downloadRate > 0 { RateLabel(direction: .down, rate: p.downloadRate) }
                        if p.uploadRate > 0 { RateLabel(direction: .up, rate: p.uploadRate) }
                    }
                    HStack(spacing: 4) {
                        Text(verbatim: "\(p.client.isEmpty ? "—" : p.client) · \(p.transport)").lineLimit(1)
                        Spacer(minLength: 4)
                        if p.isConnecting { Text("Connecting…") } else if p.isSeed { Text("Seed") } else { Text(Format.percent(p.progress)) }
                    }
                    .foregroundStyle(.secondary)
                }
                .font(.callout).padding(.vertical, 2)
                .opacity(p.isConnecting ? 0.55 : 1)
            }
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - Trackers

private struct TrackersTab: View {
    @Environment(TorrentStore.self) private var store
    let torrent: Torrent
    let trackers: [EngineTracker]

    var body: some View {
        VStack(spacing: 0) {
            if trackers.isEmpty {
                ContentUnavailableView("No trackers", systemImage: "antenna.radiowaves.left.and.right.slash",
                                       description: Text("Peers are found through DHT and peer exchange."))
            } else {
                List(trackers, id: \.url) { t in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(color(t)).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: URL(string: t.url)?.host() ?? t.url).lineLimit(1).help(t.url)
                            state(t).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if t.seeds >= 0 { Text("\(t.seeds) seeds").foregroundStyle(.secondary).monospacedDigit() }
                    }
                    .font(.callout).padding(.vertical, 2)
                }
                .scrollContentBackground(.hidden)
            }
            HStack {
                Button("Add Trackers…", systemImage: "plus") { TrackerPrompt.run(store, torrent) }
                Spacer()
                Button("Ask Again", systemImage: "arrow.clockwise") { store.engine.reannounce([torrent.id]) }
            }
            .controlSize(.small).padding(12)
        }
    }

    private func color(_ t: EngineTracker) -> Color {
        t.isWorking ? .green : t.isUpdating || !t.hasContacted ? .secondary : Theme.bad
    }

    private func state(_ t: EngineTracker) -> Text {
        if t.isUpdating { return Text("Asking…") }
        if let m = t.message, !m.isEmpty { return Text(verbatim: m) }
        if t.isWorking, t.nextAnnounce > 0 { return Text("Working · next in \(Format.duration(.seconds(t.nextAnnounce)))") }
        return t.isWorking ? Text("Working") : t.hasContacted ? Text("Not responding") : Text("Not contacted yet")
    }
}

enum TrackerPrompt {
    static func run(_ store: TorrentStore, _ torrent: Torrent) {
        let alert = NSAlert()
        alert.messageText = AppLanguage.shared.string("Add trackers")
        alert.informativeText = AppLanguage.shared.string("One address per line.")
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 360, height: 110)
        scroll.borderType = .bezelBorder
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        alert.accessoryView = scroll
        alert.addButton(withTitle: AppLanguage.shared.string("Add"))
        alert.addButton(withTitle: AppLanguage.shared.string("Cancel"))
        alert.window.initialFirstResponder = text
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let urls = text.string.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.contains("://") }
        if !urls.isEmpty { store.engine.addTrackers(urls, key: torrent.id) }
    }
}
