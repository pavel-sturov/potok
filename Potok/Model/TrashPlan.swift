import Foundation

/// Inspect the destination after the engine releases the files. Never follow links
/// or assume a folder is ours just because it has the same name as a torrent.
nonisolated struct TrashPlan {
    let root: URL
    let files: [String]

    @concurrent
    func moveToTrash() async throws {
        // libtorrent closes its file handles on its own disk thread.
        try await Task.sleep(for: .milliseconds(300))
        for url in items() { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    func items() -> [URL] {
        var owned = Set<String>(), folders = Set<String>()
        for file in files {
            let parts = file.split(separator: "/", omittingEmptySubsequences: false)
            guard !file.contains("\0"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { continue }
            owned.insert(file)
            var directory = ""
            for part in parts.dropLast() {
                directory += directory.isEmpty ? String(part) : "/" + part
                folders.insert(directory)
            }
        }

        let fm = FileManager.default
        var result: [URL] = []
        func visit(_ path: String) -> Bool {
            let url = root.appending(path: path)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return false }
            switch attrs[.type] as? FileAttributeType {
            case .typeRegular:
                guard owned.contains(path) else { return url.lastPathComponent == ".DS_Store" }
                result.append(url)
                return true
            case .typeDirectory:
                guard folders.contains(path), let names = try? fm.contentsOfDirectory(atPath: url.path) else { return false }
                let start = result.count
                var allOwned = true
                for name in names {
                    if !visit(path + "/" + name) { allOwned = false }
                }
                guard allOwned, result.count > start else { return false }
                result.replaceSubrange(start..., with: [url])
                return true
            default:
                return false
            }
        }
        let roots = Set(owned.compactMap { $0.split(separator: "/").first.map(String.init) })
        for name in roots { _ = visit(name) }
        return result.sorted { $0.path < $1.path }
    }
}
