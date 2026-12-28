import Foundation
import Observation

/// One torrent as the interface sees it. The engine only reports torrents that
/// changed, so an idle one never invalidates its row.
@Observable @dynamicMemberLookup
final class Torrent: Identifiable {
    enum Status: Equatable {
        case error(String), moving, checking, metadata, downloading, stalled, queued, paused, seeding, completed
    }

    let id: String
    private(set) var snapshot: EngineSnapshot
    private(set) var history = SpeedHistory()
    /// Exponentially smoothed, so the time estimate does not jump around.
    @ObservationIgnored private var smoothRate = 0.0
    @ObservationIgnored private(set) var sawDownloading = false
    @ObservationIgnored private(set) var runningSince: Date?
    @ObservationIgnored var hitRatioLimit = false
    @ObservationIgnored private var kindCache: (name: String, kind: ContentKind)?

    init(_ snapshot: EngineSnapshot) {
        id = snapshot.key
        self.snapshot = snapshot
        apply(snapshot)
    }

    subscript<T>(dynamicMember path: KeyPath<EngineSnapshot, T>) -> T { snapshot[keyPath: path] }

    func apply(_ new: EngineSnapshot) {
        snapshot = new
        if new.state == .downloading, !new.isPaused { sawDownloading = true }
        if new.isPaused || new.isQueued { runningSince = nil } else if runningSince == nil { runningSince = .now }
        let rate = Double(new.downloadRate)
        smoothRate = smoothRate == 0 ? rate : smoothRate * 0.8 + rate * 0.2
    }

    /// Records the current rates. Skipped once a torrent has gone fully quiet.
    func tick() {
        guard snapshot.downloadRate > 0 || snapshot.uploadRate > 0 || !history.isIdle else { return }
        history.append(down: snapshot.downloadRate, up: snapshot.uploadRate)
    }

    var displayName: String { snapshot.name.isEmpty ? id : snapshot.name }

    var isComplete: Bool {
        snapshot.hasMetadata && (snapshot.state == .seeding || snapshot.state == .finished)
    }

    var status: Status {
        if let message = snapshot.errorMessage { return .error(message) }
        if snapshot.isMoving { return .moving }
        if snapshot.state == .checking || snapshot.state == .checkingResume, !snapshot.isPaused { return .checking }
        if isComplete { return snapshot.isPaused || snapshot.isQueued ? .completed : .seeding }
        if snapshot.isPaused { return .paused }
        if snapshot.isQueued { return .queued }
        if snapshot.state == .metadata { return .metadata }
        return snapshot.downloadRate > 0 ? .downloading : .stalled
    }

    var isRunning: Bool { !snapshot.isPaused && snapshot.errorMessage == nil }

    var remaining: Int64 { max(0, snapshot.bytesWanted - snapshot.bytesDone) }

    var eta: Duration? {
        guard !isComplete, snapshot.downloadRate > 0, smoothRate > 500 else { return nil }
        let seconds = Double(remaining) / smoothRate
        return seconds < 86_400 * 60 ? .seconds(seconds) : nil
    }

    var ratio: Double {
        let base = snapshot.allTimeDownload > 0 ? snapshot.allTimeDownload : snapshot.bytesDone
        return base > 0 ? Double(snapshot.allTimeUpload) / Double(base) : 0
    }

    var kind: ContentKind {
        let name = snapshot.name
        if let kindCache, kindCache.name == name { return kindCache.kind }
        let kind = ContentKind(name: name, hasMetadata: snapshot.hasMetadata)
        if snapshot.hasMetadata { kindCache = (name, kind) }
        return kind
    }

    /// The file or folder this torrent created on disk.
    var contentURL: URL {
        URL(filePath: snapshot.savePath, directoryHint: .isDirectory).appending(path: snapshot.name)
    }
}

enum ContentKind {
    case link, folder, video, audio, image, disk, archive, app, book, file

    init(name: String, hasMetadata: Bool) {
        guard hasMetadata else { self = .link; return }
        self = switch (name as NSString).pathExtension.lowercased() {
        case "mkv", "mp4", "avi", "mov", "m4v", "webm", "ts", "wmv": .video
        case "mp3", "flac", "m4a", "ogg", "wav", "aac", "opus", "ape": .audio
        case "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff": .image
        case "iso", "img", "dmg", "vmdk", "qcow2": .disk
        case "zip", "rar", "7z", "tar", "gz", "xz", "zst", "bz2": .archive
        case "pkg", "app", "exe", "msi", "apk", "deb", "rpm": .app
        case "pdf", "epub", "fb2", "mobi", "djvu", "cbz", "cbr": .book
        case "": .folder
        // "Name v1.2" is a folder with a dot in it, not a file of type "2".
        case let ext where ext.count > 5 || ext.contains(" ") || ext.allSatisfy(\.isNumber): .folder
        default: .file
        }
    }

    var symbol: String {
        switch self {
        case .link: "link"
        case .folder: "folder.fill"
        case .video: "film.fill"
        case .audio: "music.note"
        case .image: "photo.fill"
        case .disk: "opticaldisc.fill"
        case .archive: "archivebox.fill"
        case .app: "app.fill"
        case .book: "book.closed.fill"
        case .file: "doc.fill"
        }
    }
}
