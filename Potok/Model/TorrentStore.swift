import AppKit
import Network
import Observation

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, downloading, seeding, completed, paused, problems
    var id: Self { self }

    func matches(_ t: Torrent) -> Bool {
        switch (self, t.status) {
        case (.all, _): true
        case (.downloading, .downloading), (.downloading, .stalled), (.downloading, .metadata),
             (.downloading, .queued), (.downloading, .checking): true
        case (.seeding, .seeding): true
        case (.completed, _): t.isComplete
        case (.paused, .paused): true
        case (.problems, .error): true
        default: false
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case added, name, progress, speed, size
    var id: Self { self }

    func needsUpdate(from old: EngineSnapshot, to new: EngineSnapshot) -> Bool {
        switch self {
        case .added: old.addedTime != new.addedTime
        case .name: old.name != new.name
        case .progress: old.progress != new.progress || old.addedTime != new.addedTime
        case .speed: old.downloadRate + old.uploadRate != new.downloadRate + new.uploadRate || old.addedTime != new.addedTime
        case .size: old.bytesWanted != new.bytesWanted || old.addedTime != new.addedTime
        }
    }
}

/// A torrent waiting for the user's go-ahead in the add sheet.
struct AddRequest: Identifiable {
    enum Source { case file(Data), magnet(String) }
    let id = UUID()
    let source: Source
    let metadata: EngineMetadata
}

enum TorrentImportError: Error {
    case tooLarge, invalidFile, unavailable, insecureLink

    var message: LocalizedStringResource {
        switch self {
        case .tooLarge: "The .torrent file is larger than 10 MB. Check that you selected the torrent file itself."
        case .invalidFile: "Choose a valid .torrent file or magnet link."
        case .insecureLink: "Use an HTTPS link or open a .torrent file from your Mac."
        case .unavailable: "The server could not provide the .torrent file. Check the link and try again."
        }
    }
}

struct Notice: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String
}

@Observable
final class TorrentStore: NSObject, EngineDelegate {
    private(set) var torrents: [Torrent] = []
    private(set) var visible: [Torrent] = []
    private(set) var counts: [LibraryFilter: Int] = [:]
    private(set) var history = SpeedHistory()
    private(set) var downloadRate = 0
    private(set) var uploadRate = 0
    private(set) var stats = EngineSessionStats()
    private(set) var isOnline = true
    private(set) var isReady = false

    var filter: LibraryFilter = .all { didSet { refresh() } }
    var search = "" { didSet { refresh() } }
    var sort = SortOrder(rawValue: Pref.store.string(forKey: Pref.sort) ?? "") ?? .added {
        didSet { Pref.store.set(sort.rawValue, forKey: Pref.sort); refresh() }
    }
    var selection: Set<String> = []
    var pending: [AddRequest] = []
    var isEnteringLink = false
    var notice: Notice?
    var removalCandidates: [Torrent] = []

    @ObservationIgnored var showMainWindow: (() -> Void)?
    @ObservationIgnored let engine: TorrentEngine
    @ObservationIgnored private var index: [String: Torrent] = [:]
    private var previews: [String: EngineSnapshot] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var trashAfterRemoval: [String: TrashPlan] = [:]
    @ObservationIgnored private var prefsObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var appliedConfig: [Int] = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    static let stateDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Potok", directoryHint: .isDirectory)
    }()

    init(stateDirectory: URL = TorrentStore.stateDirectory, config: EngineConfig = Pref.config) {
        engine = TorrentEngine(stateDirectory: stateDirectory, config: config)
        super.init()
        engine.delegate = self
    }

    // MARK: Lifecycle

    func start() {
        FolderAccess.restore()
        engine.start()
        schedule()
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in if self?.isOnline != online { self?.isOnline = online } }
        }
        monitor.start(queue: .global(qos: .utility))
        appliedConfig = Self.fingerprint(Pref.config)
        prefsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferencesChanged() }
        }
    }

    func shutdown(_ done: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        engine.shutdown(completion: done)
    }

    private func schedule() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common) // keeps moving while a menu is open or a list scrolls
        timer = t
    }

    private func tick() {
        ticks += 1
        // Nobody is looking: a third of the updates is plenty.
        let hidden = !NSApp.occlusionState.contains(.visible)
        if hidden && ticks % 3 != 0 { return }
        engine.poll()
        if ticks % 60 == 0 { engine.saveAll() }
        for t in torrents { t.tick() }
        // Once the graph is flat there is nothing left to redraw.
        if downloadRate > 0 || uploadRate > 0 || !history.isIdle { history.append(down: downloadRate, up: uploadRate) }
        DockProgress.update(torrents)
        updateSleepAssertion()
    }

    private func preferencesChanged() {
        let config = Pref.config, print = Self.fingerprint(config)
        guard print != appliedConfig else { return }
        appliedConfig = print
        engine.apply(config)
    }

    private static func fingerprint(_ c: EngineConfig) -> [Int] {
        [c.port, c.downloadLimit, c.uploadLimit, c.maxConnections, c.activeDownloads, c.activeSeeds]
            + [c.enableDHT, c.enableLSD, c.enablePortMapping, c.enableUTP, c.requireEncryption, c.anonymousMode].map { $0 ? 1 : 0 }
    }

    private func updateSleepAssertion() {
        let wanted = downloadRate > 0 && Pref.store.bool(forKey: Pref.keepAwake)
        if wanted, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: AppLanguage.shared.string("Downloading"))
        } else if !wanted, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    // MARK: Engine delegate

    func engineDidUpdate(_ snapshots: [EngineSnapshot]) {
        isReady = true
        var down = downloadRate, up = uploadRate
        var recount = false, reorder = false
        for s in snapshots {
            if s.isPreview {
                previews[s.key] = s
                continue
            }
            if previews[s.key] != nil { previews[s.key] = nil }
            down += s.downloadRate
            up += s.uploadRate
            if let t = index[s.key] {
                let old = t.snapshot
                down -= old.downloadRate
                up -= old.uploadRate
                let status = t.status, complete = t.isComplete
                t.apply(s)
                if status != t.status || complete != t.isComplete { recount = true }
                // A rate change alone doesn't affect a library sorted by name or date.
                if !reorder {
                    reorder = sort.needsUpdate(from: old, to: s) || (!search.isEmpty && old.name != s.name)
                }
                enforceRatio(t)
            } else {
                let t = Torrent(s)
                index[s.key] = t
                torrents.append(t)
                recount = true
                enforceRatio(t)
            }
        }
        if down != downloadRate { downloadRate = down }
        if up != uploadRate { uploadRate = up }
        if recount { updateCounts() }
        if recount || reorder { refresh() }
    }

    func engineDidUpdate(_ new: EngineSessionStats) {
        isReady = true
        let old = stats
        if old.dhtNodes != new.dhtNodes || old.peers != new.peers || old.listenPort != new.listenPort
            || old.portMapped != new.portMapped || old.hasIncoming != new.hasIncoming || old.listenError != new.listenError
            || old.payloadDownloaded != new.payloadDownloaded || old.payloadUploaded != new.payloadUploaded {
            stats = new
        }
    }

    func engineDidRemove(_ key: String) {
        previews[key] = nil
        selection.remove(key)
        if let removed = index.removeValue(forKey: key) {
            downloadRate -= removed.downloadRate
            uploadRate -= removed.uploadRate
            torrents.removeAll { $0.id == key }
            updateCounts()
            refresh()
        }
        if let plan = trashAfterRemoval.removeValue(forKey: key) { trash(plan) }
    }

    func engineDidFinish(_ key: String) {
        guard let t = index[key], t.sawDownloading else { return }
        Notifications.finished(t)
    }

    func engineDidFail(_ key: String, message: String) {
        // Ongoing errors live in the torrent's status; only failed moves need a separate word.
        guard let t = index[key], t.snapshot.errorMessage == nil else { return }
        notice = Notice(title: t.displayName, message: message)
    }

    private func enforceRatio(_ t: Torrent) {
        guard Pref.store.bool(forKey: Pref.ratioLimitOn), t.status == .seeding, !t.hitRatioLimit else { return }
        let limit = Pref.store.double(forKey: Pref.ratioLimit)
        if limit > 0, t.ratio >= limit {
            t.hitRatioLimit = true // once, so the user can still resume seeding by hand
            engine.pause([t.id])
        }
    }

    private func updateCounts() {
        var c: [LibraryFilter: Int] = [:]
        for f in LibraryFilter.allCases { c[f] = torrents.count { f.matches($0) } }
        if c != counts { counts = c }
    }

    private func refresh() {
        var list = torrents.filter { filter.matches($0) }
        if !search.isEmpty { list = list.filter { $0.displayName.localizedStandardContains(search) } }
        switch sort {
        case .added: list.sort { ($0.addedTime, $0.id) > ($1.addedTime, $1.id) }
        case .name: list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .progress: list.sort { ($0.progress, $0.addedTime) > ($1.progress, $1.addedTime) }
        case .speed: list.sort { ($0.downloadRate + $0.uploadRate, $0.addedTime) > ($1.downloadRate + $1.uploadRate, $1.addedTime) }
        case .size: list.sort { ($0.bytesWanted, $0.addedTime) > ($1.bytesWanted, $1.addedTime) }
        }
        if !list.elementsEqual(visible, by: ===) {
            visible = list
            if !selection.isEmpty { selection.formIntersection(list.map(\.id)) }
        }
    }

    // MARK: Lookup

    subscript(id: String) -> Torrent? { index[id] }
    var selected: [Torrent] { visible.filter { selection.contains($0.id) } }
    func preview(_ key: String) -> EngineSnapshot? { previews[key] }

    // MARK: Adding

    func open(_ links: [Link]) {
        guard !links.isEmpty else { return }
        showMainWindow?()
        Task {
            var requests: [AddRequest] = []
            for link in links {
                do { requests.append(try await Self.load(link)) }
                catch {
                    notice = Notice(title: AppLanguage.shared.string("Could not open the torrent"),
                                    message: Self.importMessage(for: error))
                }
            }
            guard !requests.isEmpty else { return }
            if !Pref.store.bool(forKey: Pref.askOnAdd) {
                for r in requests { add(r, to: FolderAccess.defaultFolder) }
            } else {
                pending += requests
            }
        }
    }

    func paste(_ text: String) {
        let links = Link.parse(text)
        if links.isEmpty {
            showMainWindow?()
            notice = Notice(title: AppLanguage.shared.string("No torrent link found"),
                            message: AppLanguage.shared.string("Copy a magnet link, an info-hash, or a link to a .torrent file."))
        } else {
            open(links)
        }
    }

    private static func importMessage(for error: any Error) -> String {
        if let message = error as? TorrentImportError { return AppLanguage.shared.string(message.message) }
        let e = error as NSError
        if e.domain == engineErrorDomain && e.code == EngineErrorCode.invalid.rawValue {
            return AppLanguage.shared.string("Choose a valid .torrent file or magnet link.")
        }
        return error.localizedDescription
    }

    @concurrent
    static func load(_ link: Link) async throws -> AddRequest {
        // Match libtorrent's default metadata file limit. A dropped disk image or
        // a web page should never be read into memory as an unbounded Data value.
        let limit = 10_000_000
        let data: Data
        switch link {
        case .magnet(let uri):
            return AddRequest(source: .magnet(uri), metadata: try TorrentEngine.metadata(fromMagnet: uri))
        case .torrentFile(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard attributes.isRegularFile == true else { throw TorrentImportError.invalidFile }
            guard (attributes.fileSize ?? 0) <= limit else { throw TorrentImportError.tooLarge }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else { throw TorrentImportError.tooLarge }
        case .torrentURL(let url):
            guard url.scheme?.lowercased() == "https" else { throw TorrentImportError.insecureLink }
            let (bytes, response) = try await URLSession.shared.bytes(from: url)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw TorrentImportError.unavailable
            }
            guard response.expectedContentLength <= limit else { throw TorrentImportError.tooLarge }
            var buffer = Data()
            for try await byte in bytes {
                guard buffer.count < limit else { throw TorrentImportError.tooLarge }
                buffer.append(byte)
            }
            data = buffer
        }
        return AddRequest(source: .file(data), metadata: try TorrentEngine.metadata(fromTorrentData: data))
    }

    func add(_ request: AddRequest, to folder: URL, priorities: [NSNumber]? = nil, paused: Bool = false, sequential: Bool = false) {
        let path = folder.plainPath
        switch request.source {
        case .file(let data):
            engine.addTorrentData(data, savePath: path, priorities: priorities, paused: paused,
                                  sequential: sequential, extraTrackers: Pref.trackerList, completion: added)
        case .magnet(let uri):
            engine.addMagnet(uri, savePath: path, preview: false, extraTrackers: Pref.trackerList, completion: added)
        }
    }

    private func added(_ key: String?, _ error: (any Error)?) {
        if let key {
            if filter != .all && filter != .downloading { filter = .all }
            selection = [key]
        } else if let error { report(error) }
    }

    func report(_ error: any Error) {
        let e = error as NSError
        if e.domain == engineErrorDomain, e.code == EngineErrorCode.duplicate.rawValue, let key = e.userInfo[engineErrorKeyKey] as? String {
            filter = .all
            selection = [key]
            notice = Notice(title: AppLanguage.shared.string("Already in the list"), message: e.localizedDescription)
        } else {
            notice = Notice(title: AppLanguage.shared.string("Could not add the torrent"), message: e.localizedDescription)
        }
    }

    // MARK: Actions

    func toggle(_ list: [Torrent]) {
        let running = list.filter(\.isRunning)
        if running.isEmpty { engine.resume(list.map(\.id)) } else { engine.pause(running.map(\.id)) }
    }

    func reveal(_ list: [Torrent]) {
        let urls = list.map { t in
            FileManager.default.fileExists(atPath: t.contentURL.path) ? t.contentURL : URL(filePath: t.savePath)
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func open(_ t: Torrent) {
        if t.isComplete, FileManager.default.fileExists(atPath: t.contentURL.path) { NSWorkspace.shared.open(t.contentURL) }
        else { reveal([t]) }
    }

    func copyMagnets(_ list: [Torrent]) {
        var links: [String] = []
        for (i, t) in list.enumerated() {
            engine.fetchMagnetLink(t.id) { link in
                if let link { links.append(link) }
                if i == list.count - 1, !links.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
                }
            }
        }
    }

    func moveFiles(_ t: Torrent) {
        guard let folder = FolderAccess.choose(message: "Choose a new folder for “\(t.displayName)”",
                                               start: URL(filePath: t.savePath)) else { return }
        engine.move(t.id, toPath: folder.plainPath)
    }

    func remove(_ list: [Torrent], trashFiles: Bool) {
        guard trashFiles else { return engine.remove(list.map(\.id)) }
        for t in list {
            let root = URL(filePath: t.savePath, directoryHint: .isDirectory)
            engine.fetchFiles(t.id) { [self] files in
                // The engine must let go of the files first; the trash runs once it confirms the removal.
                trashAfterRemoval[t.id] = TrashPlan(root: root, files: files.filter { !$0.isPadding }.map(\.path))
                engine.remove([t.id])
            }
        }
    }

    private func trash(_ plan: TrashPlan) {
        Task {
            do {
                try await plan.moveToTrash()
            } catch {
                notice = Notice(title: AppLanguage.shared.string("Could not move files to the Trash"),
                                message: error.localizedDescription)
            }
        }
    }
}
