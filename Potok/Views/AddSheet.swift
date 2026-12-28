import SwiftUI

struct AddSheet: View {
    @Environment(TorrentStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let request: AddRequest

    @State private var folder = FolderAccess.defaultFolder
    @State private var freeSpace: Int64?
    @State private var tree: [FileNode] = []
    @State private var fileCount = 0
    @State private var sizes: [Int: Int64] = [:]
    @State private var selected: Set<Int> = []
    @State private var sequential = false
    @State private var startNow = true
    /// Set while a magnet link is being inspected by the engine.
    @State private var previewKey: String?
    private var preview: EngineSnapshot? { previewKey.flatMap(store.preview) }
    @State private var accepted = false

    private var isMagnet: Bool { if case .magnet = request.source { true } else { false } }
    private var hasFiles: Bool { !tree.isEmpty }
    private var selectedSize: Int64 { selected.reduce(0) { $0 + (sizes[$1] ?? 0) } }
    private var title: String {
        if let name = preview?.name, !name.isEmpty { return name }
        return request.metadata.name.isEmpty ? request.metadata.infoHash : request.metadata.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding([.horizontal, .top], 20).padding(.bottom, 14)
            Divider()
            Group { if hasFiles { fileList } else { searching } }.frame(height: 290)
            Divider()
            options.padding(20)
        }
        .frame(width: 580)
        .task { await begin() }
        .task(id: folder) {
            freeSpace = nil
            let available = await FolderAccess.freeSpace(at: folder.plainPath)
            if !Task.isCancelled { freeSpace = available }
        }
        .task(id: preview?.hasMetadata) {
            guard let previewKey, preview?.hasMetadata == true, !hasFiles else { return }
            let files = await withCheckedContinuation { continuation in
                store.engine.fetchFiles(previewKey) { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled, !files.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.2)) { show(files) }
        }
        .onDisappear(perform: end)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: ContentKind(name: title, hasMetadata: hasFiles).symbol)
                .font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.down)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 46, height: 46).background(Theme.down.opacity(0.13), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if hasFiles {
                    Text("\(Format.bytes(selectedSize)) selected · \(selected.count) of \(fileCount) files").monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text("Magnet link").foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var fileList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button("Select All") { selected = Set(sizes.keys) }
                Button("Select None") { selected = [] }
                Spacer()
            }
            .buttonStyle(.plain).foregroundStyle(Theme.down).font(.callout).padding(.horizontal, 20).padding(.vertical, 8)
            List(tree, children: \.children) { node in
                HStack(spacing: 8) {
                    CheckButton(state: CheckButton.State(node.files, in: selected)) { on in
                        if on { selected.formUnion(node.files) } else { selected.subtract(node.files) }
                    }
                    Image(systemName: node.children == nil ? ContentKind(name: node.name, hasMetadata: true).symbol : "folder.fill")
                        .foregroundStyle(.secondary).frame(width: 18)
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text(Format.bytes(node.size)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private var searching: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Getting the file list").font(.headline)
            Group {
                if let p = preview, p.connectedPeers > 0 { Text("Connected to \(p.connectedPeers) peers") }
                else if store.stats.dhtNodes > 0 { Text("Asking \(store.stats.dhtNodes) DHT nodes for peers…") }
                else { Text("Connecting to the network…") }
            }
            .monospacedDigit().foregroundStyle(.secondary)
            Text("You can start now without waiting. Files are chosen later in the details panel.")
                .font(.callout).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Save to")
                Menu {
                    ForEach(FolderAccess.recent, id: \.self) { url in Button(url.lastPathComponent, systemImage: "folder") { folder = url } }
                    Divider()
                    Button("Other…") { if let url = FolderAccess.choose(message: "Choose where to save the download", start: folder) { folder = url } }
                } label: { Label(folder.lastPathComponent, systemImage: "folder.fill").labelStyle(.titleAndIcon) }
                    .fixedSize()
                Spacer()
                if let free = freeSpace {
                    let short = selectedSize > free
                    Label("\(Format.bytes(free)) free", systemImage: short ? "exclamationmark.triangle.fill" : "internaldrive")
                        .foregroundStyle(short ? AnyShapeStyle(Theme.bad) : AnyShapeStyle(.secondary)).font(.callout)
                }
            }
            HStack(spacing: 20) {
                Toggle("Start right away", isOn: $startNow)
                Toggle("Download in order", isOn: $sequential).help("Lets you watch or listen before the download ends.")
            }
            .toggleStyle(.checkbox)
            Text("Peers can see your IP address. Only transfer files you have permission to share.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Download", action: accept).keyboardShortcut(.defaultAction).disabled((isMagnet && previewKey == nil) || (hasFiles && selected.isEmpty))
            }
            .controlSize(.large)
        }
    }

    // MARK: Flow

    private func begin() async {
        switch request.source {
        case .file: show(request.metadata.files)
        case .magnet(let uri):
            let (key, error) = await withCheckedContinuation { continuation in
                store.engine.addMagnet(uri, savePath: folder.plainPath, preview: true, extraTrackers: Pref.trackerList) {
                    continuation.resume(returning: ($0, $1))
                }
            }
            // The sheet can close while the engine is still creating its preview.
            if Task.isCancelled {
                if let key { store.engine.remove([key]) }
            } else if let key {
                previewKey = key
            } else {
                dismiss()
                if let error { store.report(error) }
            }
        }
    }

    private func show(_ files: [EngineFile]) {
        let real = files.filter { !$0.isPadding }
        sizes = Dictionary(uniqueKeysWithValues: real.map { ($0.index, $0.size) })
        selected = Set(sizes.keys)
        fileCount = real.count
        tree = FileNode.build(files)
    }

    private var priorities: [NSNumber]? {
        guard hasFiles, selected.count < fileCount else { return nil }
        return (0...(sizes.keys.max() ?? 0)).map { selected.contains($0) ? 4 : 0 }
    }

    private func accept() {
        accepted = true
        if folder.plainPath != FolderAccess.defaultFolder.plainPath { FolderAccess.defaultFolder = folder }
        if !isMagnet { store.add(request, to: folder, priorities: priorities, paused: !startNow, sequential: sequential) }
        else if let previewKey { finish(previewKey) }
        dismiss()
    }

    private func finish(_ key: String) {
        store.engine.acceptPreview(key, savePath: folder.plainPath, priorities: priorities, paused: !startNow, sequential: sequential)
        store.filter = .all
        store.selection = [key]
    }

    private func end() {
        guard !accepted, let previewKey else { return }
        store.engine.remove([previewKey])
    }
}

struct CheckButton: View {
    enum State {
        case on, off, mixed
        init(_ files: [Int], in selected: Set<Int>) {
            let n = files.count { selected.contains($0) }
            self = n == 0 ? .off : n == files.count ? .on : .mixed
        }
    }
    let state: State
    let action: (Bool) -> Void

    var body: some View {
        Button { action(state != .on) } label: {
            Image(systemName: state == .on ? "checkmark.square.fill" : state == .mixed ? "minus.square.fill" : "square")
                .font(.system(size: 14))
                .foregroundStyle(state == .off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.down))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Download"))
        .accessibilityValue(state == .on ? Text("On") : state == .off ? Text("Off") : Text("Partly"))
    }
}

struct LinkSheet: View {
    @Environment(TorrentStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool
    private var links: [Link] { Link.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a link").font(.title3.weight(.semibold))
            TextField("Links", text: $text, prompt: Text(verbatim: "magnet:?xt=urn:btih:…"), axis: .vertical)
                .labelsHidden().lineLimit(4...8).textFieldStyle(.roundedBorder).font(.body.monospaced()).focused($focused)
            HStack {
                Group {
                    if text.isEmpty { Text("Magnet link, info-hash, or a link to a .torrent file") }
                    else if links.isEmpty { Label("This does not look like a torrent link", systemImage: "exclamationmark.triangle") }
                    else { Label("\(links.count) links found", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.down) }
                }
                .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Continue") {
                    let found = links
                    dismiss()
                    store.open(found)
                }
                .keyboardShortcut(.defaultAction).disabled(links.isEmpty)
            }
        }
        .padding(20).frame(width: 540)
        .onAppear { focused = true }
    }
}
