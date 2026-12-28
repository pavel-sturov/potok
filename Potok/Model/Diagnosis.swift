import Foundation

/// Explains, in plain words, why a torrent is or is not moving.
struct Finding: Identifiable, Equatable {
    enum Severity: Int, Comparable {
        case good, info, warning, blocker
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    enum Action: Equatable { case resume, startNow, retry, chooseFolder, reannounce, addTrackers, liftLimit, networkSettings }

    let id: String
    let severity: Severity
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    var action: Action?

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.severity == b.severity && a.detail == b.detail }
}

struct Diagnosis {
    struct Trackers: Equatable {
        var total = 0, working = 0, contacted = 0
        var lastMessage: String?

        init(total: Int = 0, working: Int = 0, contacted: Int = 0, lastMessage: String? = nil) {
            (self.total, self.working, self.contacted, self.lastMessage) = (total, working, contacted, lastMessage)
        }

        init(_ list: [EngineTracker]) {
            total = list.count
            working = list.count { $0.isWorking }
            contacted = list.count { $0.hasContacted && !$0.isUpdating }
            lastMessage = list.first { !$0.isWorking && $0.message != nil }?.message
        }
    }

    struct Input {
        var status: Torrent.Status = .downloading
        var downloadRate = 0
        var connectedPeers = 0
        var connectedSeeds = 0
        var knownPeers = 0
        var swarmSeeds = -1
        var availability = -1.0
        var progress = 0.0
        var remaining: Int64 = 0
        var isPrivate = false
        var trackers = Trackers()
        var freeSpace: Int64?
        var isOnline = true
        var dhtEnabled = true
        var dhtNodes = 0
        var isListening = true
        var isReachable = true
        var downloadLimit = 0
        var activeDownloads = 5
        var secondsRunning = 60
    }

    /// Most important first.
    static func run(_ i: Input) -> [Finding] {
        var out: [Finding] = []
        func add(_ id: String, _ s: Finding.Severity, _ title: LocalizedStringResource,
                 _ detail: LocalizedStringResource, _ action: Finding.Action? = nil) {
            out.append(Finding(id: id, severity: s, title: title, detail: detail, action: action))
        }

        switch i.status {
        case .error(let message):
            let m = message.lowercased()
            if m.contains("no space") {
                add("disk-full", .blocker, "The disk is full", "Free up some space, then try again.", .retry)
            } else if m.contains("permission") || m.contains("not permitted") {
                add("no-access", .blocker, "No access to the folder",
                    "macOS did not let Potok write there. Choose the folder again to restore access.", .chooseFolder)
            } else if m.contains("no such file") || m.contains("mismatching file size") {
                add("missing", .blocker, "The files are gone",
                    "The download folder was moved, deleted, or its drive is not connected.", .retry)
            } else {
                add("error", .blocker, "The torrent stopped with an error", "\(message)", .retry)
            }
            return out
        case .paused:
            return [Finding(id: "paused", severity: .info, title: "Paused", detail: "You paused this torrent.", action: .resume)]
        case .queued:
            return [Finding(id: "queued", severity: .info, title: "Waiting in the queue",
                            detail: "Potok runs \(i.activeDownloads) downloads at a time. This one starts when a slot frees up.",
                            action: .startNow)]
        case .checking:
            return [Finding(id: "checking", severity: .info, title: "Checking files",
                            detail: "Comparing what is on disk with the torrent. Nothing is downloaded until this ends.")]
        case .moving:
            return [Finding(id: "moving", severity: .info, title: "Moving files", detail: "The download continues when the move is done.")]
        case .seeding, .completed:
            return [Finding(id: "done", severity: .good, title: "Download complete", detail: "Every piece has been verified.")]
        case .metadata, .downloading, .stalled:
            break
        }

        guard i.isOnline else {
            add("offline", .blocker, "No internet connection", "The download continues by itself once you are back online.")
            return out
        }
        if !i.isListening {
            add("port", .blocker, "The port is taken", "Another app is using it. Pick a different port in Settings.", .networkSettings)
        }
        if let free = i.freeSpace, i.remaining > free {
            add("space", .blocker, "Not enough disk space",
                "\(Format.bytes(i.remaining)) left to download, but only \(Format.bytes(free)) free.", .chooseFolder)
        }

        let trackersDead = i.trackers.total > 0 && i.trackers.contacted == i.trackers.total && i.trackers.working == 0
        let dhtUsable = i.dhtEnabled && !i.isPrivate
        let searching = i.secondsRunning < 45

        if i.connectedPeers == 0 {
            if searching {
                add("searching", .info, "Looking for peers", "This usually takes up to a minute.")
            } else if i.knownPeers > 0 {
                add("unreachable", .warning, "Peers do not answer",
                    "\(i.knownPeers) addresses are known, but none of them accepted a connection yet.", .reannounce)
            } else if i.trackers.total == 0 && !dhtUsable {
                add("no-sources", .blocker, "Nowhere to look for peers",
                    "The torrent has no trackers and DHT is off. Turn on DHT or add a tracker.", .addTrackers)
            } else if i.trackers.total == 0 && i.dhtNodes == 0 {
                add("dht-empty", .warning, "Cannot reach the peer network",
                    "The link has no trackers and DHT is not answering. A VPN or firewall may be blocking UDP.", .addTrackers)
            } else {
                add("nobody", .blocker, "Nobody is sharing this torrent",
                    "Trackers and DHT know no peers. The torrent is probably dead: try another one or come back later.", .reannounce)
            }
        } else if i.status == .metadata, i.secondsRunning > 90 {
            add("no-metadata", .warning, "The file list is not coming",
                "Peers are connected, but none of them has the list. The link is probably dead or fake.", .reannounce)
        } else if i.status == .metadata {
            add("metadata", .info, "Getting the file list", "Connected to \(i.connectedPeers) peers, waiting for one of them to send it.")
        } else if i.downloadRate == 0 {
            if i.connectedSeeds == 0, i.availability >= 0, i.availability < 1 {
                add("incomplete", .blocker, "Nobody online has the whole torrent",
                    "Connected peers hold only part of the data. It resumes when a seed shows up.", .reannounce)
            } else {
                add("choked", .info, "Waiting for our turn",
                    "\(i.connectedPeers) peers are connected but busy with others. They usually start sending within a few minutes.")
            }
        }

        // Silent trackers do not matter while data is flowing.
        if trackersDead, i.downloadRate == 0 {
            let detail: LocalizedStringResource = if let m = i.trackers.lastMessage { "Last answer: \(m)" }
                else { "None of the \(i.trackers.total) trackers responded." }
            add("trackers", i.connectedPeers == 0 ? .warning : .info, "Trackers are not responding", detail, .reannounce)
        }
        if i.downloadLimit > 0, i.downloadRate > i.downloadLimit * 85 / 100 {
            add("limit", .info, "Held back by your speed limit",
                "Downloads are capped at \(Format.rate(i.downloadLimit)).", .liftLimit)
        }
        if !i.isReachable {
            add("closed", .info, "Incoming connections are blocked",
                "Downloads work, but fewer peers can reach you. Forward the port on your router to speed things up.", .networkSettings)
        }
        if out.isEmpty, i.downloadRate > 0 {
            add("healthy", .good, "Everything is fine", "Receiving from \(i.connectedPeers) peers.")
        }
        return out.enumerated().sorted { ($0.element.severity, -$0.offset) > ($1.element.severity, -$1.offset) }.map(\.element)
    }
}
