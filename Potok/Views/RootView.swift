import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(TorrentStore.self) private var store
    @AppStorage(Pref.inspector) private var showInspector = true
    @AppStorage(Pref.slowMode) private var slowMode = false
    @State private var isDropTarget = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 190, ideal: 214, max: 280)
        } detail: {
            LibraryView()
                .toolbar { toolbar }
                .searchable(text: $store.search, placement: .toolbar, prompt: "Search torrents")
        }
        .inspector(isPresented: $showInspector) {
            InspectorView().inspectorColumnWidth(min: 290, ideal: 330, max: 460)
        }
        .onAppear {
            store.showMainWindow = { [openWindow] in
                openWindow(id: "main")
                NSApp.activate()
            }
        }
        .overlay { if isDropTarget { DropOverlay().transition(.opacity) } }
        .animation(.easeOut(duration: 0.15), value: isDropTarget)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTarget, perform: drop)
        .sheet(item: Binding(get: { store.pending.first }, set: { if $0 == nil, !store.pending.isEmpty { store.pending.removeFirst() } })) {
            AddSheet(request: $0).id($0.id)
        }
        .sheet(isPresented: $store.isEnteringLink) { LinkSheet() }
        .alert(store.notice?.title ?? "", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK") {}
        } message: { Text(store.notice?.message ?? "") }
        .confirmationDialog(removalTitle, isPresented: Binding(get: { !store.removalCandidates.isEmpty }, set: { if !$0 { store.removalCandidates = [] } })) {
            let list = store.removalCandidates
            Button("Remove from List") { store.remove(list, trashFiles: false) }
            Button("Remove and Move Files to Trash", role: .destructive) { store.remove(list, trashFiles: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Files stay on disk if you only remove the torrent from the list.") }
    }

    private var removalTitle: Text {
        let list = store.removalCandidates
        return list.count == 1 ? Text("Remove “\(list[0].displayName)”?") : Text("Remove \(list.count) torrents?")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var store = store
        let selected = store.selected, running = selected.contains(where: \.isRunning)
        ToolbarItem(placement: .navigation) {
            Menu {
                Button("Open Torrent…", systemImage: "folder") { OpenPanel.run(store) }
                Button("Add Link…", systemImage: "link") { store.isEnteringLink = true }
            } label: { Label("Add", systemImage: "plus") } primaryAction: { store.isEnteringLink = true }
                .help("Add a torrent")
        }
        ToolbarItemGroup {
            Button(running ? "Pause" : "Resume", systemImage: running ? "pause.fill" : "play.fill") { store.toggle(selected) }
                .contentTransition(.symbolEffect(.replace))
                .disabled(selected.isEmpty)
                .help(running ? "Pause" : "Resume")
            Button("Remove…", systemImage: "trash") { store.removalCandidates = selected }
                .disabled(selected.isEmpty).help("Remove…")
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup {
            Toggle("Slow Mode", systemImage: slowMode ? "tortoise.fill" : "tortoise", isOn: $slowMode)
                .help("Slow Mode: leave bandwidth for everything else")
            Menu {
                Picker("Sort By", selection: $store.sort) { ForEach(SortOrder.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            } label: { Label("Sort By", systemImage: "arrow.up.arrow.down") }
                .menuIndicator(.hidden).help("Sort By")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Show Details", systemImage: "sidebar.right") { showInspector.toggle() }.help("Show Details")
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        Task {
            var links: [Link] = []
            for p in providers {
                if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await p.loadURL(), let link = Link(url: url) { links.append(link) }
                } else if let text = await p.loadText() {
                    links += Link.parse(text)
                }
            }
            if !links.isEmpty { store.open(links) }
        }
        return true
    }
}

private extension NSItemProvider {
    func loadURL() async -> URL? {
        await withCheckedContinuation { c in _ = loadObject(ofClass: URL.self) { url, _ in c.resume(returning: url) } }
    }
    func loadText() async -> String? {
        await withCheckedContinuation { c in _ = loadObject(ofClass: String.self) { text, _ in c.resume(returning: text) } }
    }
}

private struct DropOverlay: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.to.line").font(.system(size: 34, weight: .medium)).foregroundStyle(Theme.down)
                Text("Drop to add").font(.title2.weight(.semibold))
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.down, lineWidth: 2.5).padding(10) }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
