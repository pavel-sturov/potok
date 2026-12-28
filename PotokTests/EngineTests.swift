import CryptoKit
import Foundation
import Testing
@testable import Potok

/// Two real engines on the loopback interface: one seeds, the other downloads.
@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor
final class EngineTests {
    final class Recorder: NSObject, EngineDelegate {
        var latest: [String: EngineSnapshot] = [:]
        var finished: Set<String> = [], removed: Set<String> = [], gotMetadata: Set<String> = []
        var stats: EngineSessionStats?
        func engineDidUpdate(_ s: [EngineSnapshot]) { for x in s { latest[x.key] = x } }
        func engineDidUpdate(_ s: EngineSessionStats) { stats = s }
        func engineDidRemove(_ key: String) { removed.insert(key) }
        func engineDidFinish(_ key: String) { finished.insert(key) }
        func engineDidReceiveMetadata(_ key: String) { gotMetadata.insert(key) }
        func engineDidFail(_ key: String, message: String) { Issue.record("engine error: \(message)") }
    }

    final class Node {
        let engine: TorrentEngine, recorder = Recorder(), port: Int, state: URL, files: URL
        init(_ root: URL, _ name: String, port: Int) throws {
            self.port = port
            state = root.appending(path: name + "-state"); files = root.appending(path: name + "-files")
            for d in [state, files] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            let c = EngineConfig()
            c.isolated = true; c.port = port; c.maxConnections = 50; c.activeDownloads = 5; c.activeSeeds = 5; c.enableUTP = true
            engine = TorrentEngine(stateDirectory: state, config: c)
            engine.delegate = recorder
            engine.start()
        }
        func add(_ torrent: Data, priorities: [NSNumber]? = nil) async throws -> String {
            try await withCheckedThrowingContinuation { k in
                engine.addTorrentData(torrent, savePath: files.path, priorities: priorities, paused: false, sequential: false, extraTrackers: []) { key, error in
                    if let key { k.resume(returning: key) } else { k.resume(throwing: error!) }
                }
            }
        }
        func previewMagnet(_ uri: String) async throws -> String {
            try await withCheckedThrowingContinuation { k in
                engine.addMagnet(uri, savePath: files.path, preview: true, extraTrackers: []) { key, error in
                    if let key { k.resume(returning: key) } else { k.resume(throwing: error!) }
                }
            }
        }
        func stop() async { await withCheckedContinuation { k in engine.shutdown { k.resume() } } }

        func wait(_ what: String, seconds: Double = 30, _ done: () -> Bool) async throws {
            let end = Date.now.addingTimeInterval(seconds)
            while !done() {
                guard Date.now < end else { throw Timeout(what: what) }
                engine.poll()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    struct Timeout: Error { let what: String }

    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "potok-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// "Album" with two random files and one small text.
    private func makeContent(in folder: URL) throws -> (names: [String], torrent: Data) {
        let album = folder.appending(path: "Album")
        try FileManager.default.createDirectory(at: album.appending(path: "extra"), withIntermediateDirectories: true)
        for (name, size) in [("one.bin", 24_000_000), ("two.bin", 9_000_000), ("extra/note.txt", 1200)] {
            var bytes = [UInt8](repeating: 0, count: size)
            arc4random_buf(&bytes, size)
            try Data(bytes).write(to: album.appending(path: name))
        }
        return (["Album/one.bin", "Album/two.bin", "Album/extra/note.txt"],
                try TorrentEngine.createTorrent(forPath: album.path, pieceLength: 65_536))
    }

    private func hash(_ url: URL) throws -> String { SHA256.hash(data: try Data(contentsOf: url)).description }

    @Test func downloadsFromAPeerAndSurvivesRestart() async throws {
        let seed = try Node(root, "seed", port: 47_811), leech = try Node(root, "leech", port: 47_812)
        let (names, torrent) = try makeContent(in: seed.files)
        let meta = try TorrentEngine.metadata(fromTorrentData: torrent)
        #expect(meta.name == "Album")
        #expect(meta.files.filter { !$0.isPadding }.count == 3)

        let key = try await seed.add(torrent)
        #expect(key == meta.infoHash)
        try await seed.wait("seeding") { seed.recorder.latest[key]?.state == .seeding }

        #expect(try await leech.add(torrent) == key)
        leech.engine.connect(key, host: "127.0.0.1", port: seed.port)
        try await leech.wait("download") { leech.recorder.finished.contains(key) && leech.recorder.latest[key]?.progress == 1 }
        for n in names { #expect(try hash(seed.files.appending(path: n)) == hash(leech.files.appending(path: n))) }
        let map = try #require(leech.recorder.latest[key]?.pieceMap)
        #expect(map.count == engineRowBuckets && map.allSatisfy { $0 == 255 })

        // A duplicate is refused and points at the existing torrent.
        do { _ = try await leech.add(torrent); Issue.record("duplicate accepted") }
        catch let e as NSError {
            #expect(e.code == EngineErrorCode.duplicate.rawValue)
            #expect(e.userInfo[engineErrorKeyKey] as? String == key)
        }

        // libtorrent folds traffic into the lifetime counters once a second; this transfer was faster than that.
        try await leech.wait("counters") { leech.recorder.latest[key]?.allTimeDownload ?? 0 > 30_000_000 }

        // Same state directory, new process as far as the engine can tell.
        await leech.stop()
        let again = try Node(root, "leech", port: 47_813)
        try await again.wait("restore") { again.recorder.latest[key]?.state == .seeding }
        #expect(again.recorder.latest[key]?.allTimeDownload ?? 0 > 30_000_000)
        #expect(again.recorder.latest[key]?.name == "Album")

        again.engine.remove([key])
        try await again.wait("removal") { again.recorder.removed.contains(key) }
        #expect(FileManager.default.fileExists(atPath: again.files.appending(path: names[0]).path), "removal must keep the files")
        #expect(try FileManager.default.contentsOfDirectory(atPath: again.state.appending(path: "Torrents").path).isEmpty)
        await again.stop()
        await seed.stop()
    }

    @Test func magnetPreviewThenOnlyChosenFiles() async throws {
        let seed = try Node(root, "seed", port: 47_821), leech = try Node(root, "leech", port: 47_822)
        let (names, torrent) = try makeContent(in: seed.files)
        let key = try await seed.add(torrent)
        try await seed.wait("seeding") { seed.recorder.latest[key]?.state == .seeding }

        #expect(try await leech.previewMagnet("magnet:?xt=urn:btih:\(key)") == key)
        leech.engine.connect(key, host: "127.0.0.1", port: seed.port)
        try await leech.wait("metadata") { leech.recorder.latest[key]?.hasMetadata == true }
        #expect(leech.recorder.latest[key]?.isPreview == true)
        try await Task.sleep(for: .seconds(1))
        leech.engine.poll()
        #expect(leech.recorder.latest[key]?.allTimeDownload == 0, "a preview must not download anything")

        let files = await withCheckedContinuation { k in leech.engine.fetchFiles(key) { k.resume(returning: $0) } }
        let elsewhere = root.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let wanted = names[1]
        leech.engine.acceptPreview(key, savePath: elsewhere.path, priorities: files.map { $0.path == wanted ? 4 : 0 }, paused: false, sequential: false)
        // Must not sit out libtorrent's reconnect delay after the preview.
        try await leech.wait("download", seconds: 8) { leech.recorder.latest[key].map { !$0.isPreview && $0.progress == 1 && $0.bytesWanted == 9_000_000 } ?? false }
        #expect(try hash(seed.files.appending(path: wanted)) == hash(elsewhere.appending(path: wanted)))
        #expect(!FileManager.default.fileExists(atPath: elsewhere.appending(path: names[0]).path))
        await leech.stop()
        await seed.stop()
    }

    @Test func pauseResumeAndDetails() async throws {
        let seed = try Node(root, "seed", port: 47_831), leech = try Node(root, "leech", port: 47_832)
        let (_, torrent) = try makeContent(in: seed.files)
        let key = try await seed.add(torrent)
        try await seed.wait("seeding") { seed.recorder.latest[key]?.state == .seeding }
        _ = try await leech.add(torrent)
        leech.engine.setDownloadLimit(12_000_000, uploadLimit: 0, keys: [key])
        leech.engine.pause([key])
        try await leech.wait("pause") { leech.recorder.latest[key]?.isPaused == true }
        #expect(leech.recorder.latest[key]?.downloadLimit == 12_000_000)
        leech.engine.resume([key])
        try await leech.wait("resume") { leech.recorder.latest[key]?.isPaused == false && leech.recorder.latest[key]?.isQueued == false }
        leech.engine.connect(key, host: "127.0.0.1", port: seed.port)
        let started = Date.now
        try await leech.wait("download") { leech.recorder.latest[key]?.progress == 1 }
        #expect(Date.now.timeIntervalSince(started) > 1.5, "33 MB at 12 MB/s cannot finish sooner: the limit is ignored")

        let details = await withCheckedContinuation { k in
            leech.engine.fetchDetails(key, sections: [.pieces, .files, .peers, .trackers], cellCount: 100) { k.resume(returning: $0) }
        }
        let d = try #require(details)
        #expect(d.cells.count == 100 && d.cells.allSatisfy { $0 >> 6 == 3 })
        #expect(d.trackers.isEmpty)
        let done = d.fileProgress.withUnsafeBytes { $0.bindMemory(to: Int64.self).reduce(0, +) }
        #expect(done >= 33_001_200)
        await leech.stop()
        await seed.stop()
    }

    @Test func rejectsGarbage() {
        #expect(throws: (any Error).self) { try TorrentEngine.metadata(fromTorrentData: Data("not a torrent".utf8)) }
        #expect(throws: (any Error).self) { try TorrentEngine.metadata(fromMagnet: "magnet:?dn=nothing") }
    }
}
