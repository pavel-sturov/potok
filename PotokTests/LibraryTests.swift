import Foundation
import Testing
@testable import Potok

@MainActor struct LibraryTests {
    /// Match the immutable snapshots delivered to Swift by the Objective-C++ bridge.
    private func snapshot(_ id: String, down: Int, up: Int = 0, name: String = "Sample", complete: Bool = false) -> EngineSnapshot {
        let s = EngineSnapshot()
        let state: EngineState = complete ? .seeding : .downloading
        s.setValuesForKeys(["key": id, "name": name, "state": state.rawValue, "hasMetadata": true,
                            "downloadRate": down, "uploadRate": up, "progress": complete ? 1.0 : 0.1])
        return s
    }

    @Test func partialUpdatesPreserveRatesAndFilters() {
        let store = TorrentStore(config: EngineConfig())
        store.engineDidUpdate([snapshot("a", down: 10), snapshot("b", down: 25, up: 7)])
        store.filter = .downloading
        #expect(store.counts[.downloading] == 2)
        store.engineDidUpdate([snapshot("a", down: 50)])
        #expect(store.downloadRate == 75 && store.uploadRate == 7)
        store.engineDidUpdate([snapshot("b", down: 0, up: 14, complete: true)])
        #expect(store.visible.map(\.id) == ["a"])
        #expect(store.counts[.completed] == 1 && store.counts[.seeding] == 1)
        #expect(store.downloadRate == 50 && store.uploadRate == 14)
        store.selection = ["a"]
        store.search = "New name"
        #expect(store.visible.isEmpty && store.selection.isEmpty && store.selected.isEmpty)
        store.engineDidUpdate([snapshot("a", down: 2, name: "New name")])
        #expect(store.visible.map(\.id) == ["a"])
        store.engineDidRemove("a")
        store.engineDidRemove("b")
        #expect(store.downloadRate == 0 && store.uploadRate == 0)
        #expect(store.torrents.isEmpty && store.visible.isEmpty && store.counts[.all] == 0)
    }

    @Test func plainHTTPHasAnActionableError() async throws {
        let url = try #require(URL(string: "http://example.org/a.torrent"))
        await #expect(throws: TorrentImportError.insecureLink) { try await TorrentStore.load(.torrentURL(url)) }
    }

    @Test func rejectsOversizedFilesBeforeParsing() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let file = try FileHandle(forWritingTo: path)
        try file.truncate(atOffset: 10_000_001)
        try file.close()
        await #expect(throws: TorrentImportError.tooLarge) { try await TorrentStore.load(.torrentFile(path)) }
    }

    @Test func onlyRelevantChangesInvalidateOrdering() {
        let old = snapshot("a", down: 1)
        let fast = snapshot("a", down: 2)
        let renamed = snapshot("a", down: 2, name: "Actual file")
        #expect(SortOrder.speed.needsUpdate(from: old, to: fast))
        #expect(!SortOrder.added.needsUpdate(from: old, to: fast))
        #expect(!SortOrder.name.needsUpdate(from: old, to: fast))
        #expect(SortOrder.name.needsUpdate(from: old, to: renamed))
        #expect(SortOrder.progress.needsUpdate(from: old, to: snapshot("a", down: 0, complete: true)))
    }
}
