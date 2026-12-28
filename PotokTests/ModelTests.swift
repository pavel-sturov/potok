import Foundation
import Testing
@testable import Potok

@MainActor struct LinkTests {
    let hash = "0123456789abcdef0123456789abcdef01234567"

    @Test func findsMagnetInsideText() {
        #expect(Link.parse("look: magnet:?xt=urn:btih:\(hash)&dn=Name\nthanks") == [.magnet("magnet:?xt=urn:btih:\(hash)&dn=Name")])
    }
    @Test func acceptsBareHash() { #expect(Link.parse(" \(hash) ") == [.magnet("magnet:?xt=urn:btih:\(hash)")]) }
    @Test func dropsDuplicatesAndNoise() {
        #expect(Link.parse("\(hash) \(hash) hello magnet:?dn=x").count == 1)
        #expect(Link.parse("just some words").isEmpty)
    }
    @Test func acceptsWebLink() { #expect(Link.parse("https://example.org/a.torrent") == [.torrentURL(URL(string: "https://example.org/a.torrent")!)]) }
}

@MainActor struct DiagnosisTests {
    private func first(_ change: (inout Diagnosis.Input) -> Void) -> Finding? {
        var i = Diagnosis.Input()
        i.status = .stalled
        i.dhtNodes = 200
        change(&i)
        return Diagnosis.run(i).first
    }

    @Test func deadTorrent() { #expect(first { _ in }?.id == "nobody") }
    @Test func justStarted() { #expect(first { $0.secondsRunning = 5 }?.id == "searching") }
    @Test func offlineWinsOverEverything() { #expect(first { $0.isOnline = false; $0.isListening = false }?.id == "offline") }
    @Test func noTrackersNoDHT() { #expect(first { $0.dhtEnabled = false }?.id == "no-sources") }
    @Test func privateTorrentIgnoresDHT() { #expect(first { $0.isPrivate = true }?.id == "no-sources") }
    @Test func silentDHT() { #expect(first { $0.dhtNodes = 0 }?.id == "dht-empty") }
    @Test func incompleteSwarm() { #expect(first { $0.connectedPeers = 4; $0.availability = 0.7 }?.id == "incomplete") }
    @Test func choked() { #expect(first { $0.connectedPeers = 4; $0.connectedSeeds = 2; $0.availability = 2.1 }?.id == "choked") }
    @Test func diskSpace() { #expect(first { $0.remaining = 10; $0.freeSpace = 5; $0.connectedPeers = 3; $0.downloadRate = 100 }?.id == "space") }
    @Test func magnetWithoutMetadata() {
        #expect(first { $0.status = .metadata; $0.connectedPeers = 9 }?.id == "metadata")
        #expect(first { $0.status = .metadata; $0.connectedPeers = 9; $0.secondsRunning = 120 }?.id == "no-metadata")
    }
    @Test func knownErrors() {
        #expect(first { $0.status = .error("No space left on device") }?.id == "disk-full")
        #expect(first { $0.status = .error("Operation not permitted") }?.action == .chooseFolder)
    }
    @Test func healthy() {
        let f = first { $0.status = .downloading; $0.downloadRate = 5_000_000; $0.connectedPeers = 20 }
        #expect(f?.id == "healthy" && f?.severity == .good)
    }
    @Test func silentTrackersMatterOnlyWithoutData() {
        let dead = Diagnosis.Trackers(total: 2, working: 0, contacted: 2)
        #expect(Diagnosis.run(.init(status: .downloading, downloadRate: 1000, connectedPeers: 9, trackers: dead)).map(\.id) == ["healthy"])
        #expect(Diagnosis.run(.init(status: .stalled, connectedPeers: 9, trackers: dead)).contains { $0.id == "trackers" })
    }
    @Test func hittingTheLimit() {
        let all = Diagnosis.run(.init(status: .downloading, downloadRate: 990_000, connectedPeers: 9, downloadLimit: 1_000_000))
        #expect(all.contains { $0.id == "limit" && $0.action == .liftLimit })
    }
}

@MainActor final class TrashPlanTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "trash-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: root) }
    private func touch(_ path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
    }
    private func plan(_ files: [String]) -> [String] {
        TrashPlan(root: root, files: files).items().map { String($0.path.dropFirst(root.path.count + 1)) }
    }

    @Test func wholeFolderWhenItIsOurs() throws {
        try ["A/1", "A/b/2", "A/.DS_Store"].forEach(touch)
        #expect(plan(["A/1", "A/b/2"]) == ["A"])
    }
    @Test func keepsForeignFiles() throws {
        try ["A/1", "A/mine.txt"].forEach(touch)
        #expect(plan(["A/1", "A/2"]) == ["A/1"])
    }
    @Test func singleFile() throws {
        try ["x.iso", "other"].forEach(touch)
        #expect(plan(["x.iso"]) == ["x.iso"])
    }
    @Test func unrelatedFilesAndEmptyFoldersStayPut() throws {
        try touch("A/movie.mkv")
        try touch("A/notes.DS_Store")
        try FileManager.default.createDirectory(at: root.appending(path: "A/empty"), withIntermediateDirectories: true)
        #expect(plan(["A/movie.mkv"]) == ["A/movie.mkv"])
        #expect(plan(["A/nothing"]) == [])
    }

    @Test func skipsSymlinksAndInvalidPaths() throws {
        try touch("A/owned.txt")
        try touch("Elsewhere/personal.txt")
        try FileManager.default.createSymbolicLink(at: root.appending(path: "A/link"),
                                                   withDestinationURL: root.appending(path: "Elsewhere"))
        #expect(plan(["A/link/personal.txt", "A/owned.txt", "A/../Elsewhere/personal.txt"]) == ["A/owned.txt"])
        #expect(plan(["/A/owned.txt", "A/./owned.txt", "A//owned.txt", "A/link"]) == [])
        #expect(plan(["Elsewhere/personal.txt/subfile"]) == [])
    }

    @Test func neverTheRoot() throws {
        try touch("A/1")
        #expect(plan(["", ".", "..", "../x", "missing/1"]).isEmpty)
    }
}

@MainActor struct FormatTests {
    @Test func percentNeverRoundsUpToDone() {
        #expect(!Format.percent(0.99999).contains("100"))
        #expect(Format.percent(1).contains("100"))
    }
    @Test func protectsEngineLimitsFromInvalidInput() {
        #expect(Pref.bytesPerSecond(-1) == 0)
        #expect(Pref.bytesPerSecond(2_000) == 2_000_000)
        #expect(Pref.bytesPerSecond(Int.max) == 2_147_483_000)
    }
    @Test func rateHasNoBareBytes() {
        #expect(Format.rate(0) == Format.rate(300))
        #expect(Format.rate(0) != Format.rate(2000))
    }
    @Test func kinds() {
        #expect(ContentKind(name: "debian-13.iso", hasMetadata: true) == .disk)
        #expect(ContentKind(name: "Some Show v1.2", hasMetadata: true) == .folder)
        #expect(ContentKind(name: "anything.mkv", hasMetadata: false) == .link)
    }
}
