import AppKit

/// Keeps the sandbox open for folders the user picked, across launches.
enum FolderAccess {
    private static let key = "folderBookmarks"
    private static var open: Set<String> = []

    static var downloads: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
    }

    /// Where new torrents go unless told otherwise.
    static var defaultFolder: URL {
        get {
            guard let path = Pref.store.string(forKey: Pref.downloadFolder), !path.isEmpty else { return downloads }
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        set { Pref.store.set(newValue.path(percentEncoded: false).trimmedSlash, forKey: Pref.downloadFolder) }
    }

    static var recent: [URL] {
        let saved = (Pref.store.dictionary(forKey: key) ?? [:]).keys.sorted()
        var seen: Set<String> = []
        return ([defaultFolder.plainPath, downloads.plainPath] + saved)
            .filter { seen.insert($0).inserted }
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// Call at launch, before the engine touches any file.
    static func restore() {
        var saved = bookmarks
        for (path, data) in saved {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                                     bookmarkDataIsStale: &stale) else { continue }
            guard url.startAccessingSecurityScopedResource() else { continue }
            open.insert(path)
            if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) { saved[path] = fresh }
        }
        Pref.store.set(saved, forKey: key)
    }

    static func remember(_ url: URL) {
        guard let data = try? url.bookmarkData(options: .withSecurityScope) else { return }
        let path = url.plainPath
        var saved = bookmarks
        saved[path] = data
        Pref.store.set(saved, forKey: key)
        if !open.contains(path), url.startAccessingSecurityScopedResource() { open.insert(path) }
    }

    /// Asks for a folder and keeps access to it.
    static func choose(message: LocalizedStringResource, start: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = start ?? defaultFolder
        panel.message = AppLanguage.shared.string(message)
        panel.prompt = AppLanguage.shared.string("Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        remember(url)
        return url
    }

    @concurrent
    static func freeSpace(at path: String) async -> Int64? {
        // The folder may not exist yet; its nearest existing parent is on the same volume.
        var url = URL(filePath: path, directoryHint: .isDirectory)
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        // Removable volumes can report zero for important usage while still having space.
        if let available = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, available > 0 { return available }
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init)
    }

    private static var bookmarks: [String: Data] {
        Pref.store.dictionary(forKey: key) as? [String: Data] ?? [:]
    }
}

extension String {
    var trimmedSlash: String { count > 1 && hasSuffix("/") ? String(dropLast()) : self }
}

extension URL {
    var plainPath: String { path(percentEncoded: false).trimmedSlash }
}
