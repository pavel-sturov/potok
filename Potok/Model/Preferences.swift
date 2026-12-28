import Foundation

/// User settings. Views bind to the same keys with `@AppStorage`; the store
/// watches `UserDefaults` and pushes changes into the engine.
enum Pref {
    static let language = "appLanguage"
    static let port = "port"
    static let downloadFolder = "downloadFolder"
    static let downloadLimit = "downloadLimitKB"
    static let uploadLimit = "uploadLimitKB"
    static let slowMode = "slowMode"
    static let slowDownload = "slowDownloadKB"
    static let slowUpload = "slowUploadKB"
    static let maxConnections = "maxConnections"
    static let activeDownloads = "activeDownloads"
    static let activeSeeds = "activeSeeds"
    static let ratioLimitOn = "ratioLimitOn"
    static let ratioLimit = "ratioLimit"
    static let dht = "enableDHT"
    static let lsd = "enableLSD"
    static let portMapping = "enablePortMapping"
    static let utp = "enableUTP"
    static let requireEncryption = "requireEncryption"
    static let anonymous = "anonymousMode"
    static let extraTrackers = "extraTrackers"
    static let askOnAdd = "askOnAdd"
    static let notify = "notifyOnFinish"
    static let keepAwake = "keepAwake"
    static let menuBar = "showMenuBar"
    static let menuBarSpeed = "showMenuBarSpeed"
    static let sort = "sortOrder"
    static let inspector = "showInspector"

    static var store: UserDefaults { .standard }

    static func registerDefaults() {
        store.register(defaults: [
            downloadLimit: 0, uploadLimit: 0,
            slowMode: false, slowDownload: 1000, slowUpload: 200,
            maxConnections: 500, activeDownloads: 5, activeSeeds: 10,
            ratioLimitOn: false, ratioLimit: 2.0,
            dht: true, lsd: true, portMapping: true, utp: true,
            requireEncryption: false, anonymous: false, extraTrackers: "",
            askOnAdd: true, notify: true, keepAwake: true,
            menuBar: true, menuBarSpeed: false, inspector: true,
        ])
        // A random high port avoids both ISP throttling of 6881 and clashes with other clients.
        if store.integer(forKey: port) == 0 { store.set(Int.random(in: 50_000...62_000), forKey: port) }
    }

    static func bytesPerSecond(_ kilobytes: Int) -> Int {
        min(max(0, kilobytes), Int(Int32.max) / 1000) * 1000
    }

    static var config: EngineConfig {
        let c = EngineConfig()
        let slow = store.bool(forKey: slowMode)
        c.port = min(max(store.integer(forKey: port), 1024), 65_535)
        c.downloadLimit = bytesPerSecond(store.integer(forKey: slow ? slowDownload : downloadLimit))
        c.uploadLimit = bytesPerSecond(store.integer(forKey: slow ? slowUpload : uploadLimit))
        c.maxConnections = max(store.integer(forKey: maxConnections), 10)
        c.activeDownloads = max(store.integer(forKey: activeDownloads), 1)
        c.activeSeeds = max(store.integer(forKey: activeSeeds), 1)
        c.enableDHT = store.bool(forKey: dht)
        c.enableLSD = store.bool(forKey: lsd)
        c.enablePortMapping = store.bool(forKey: portMapping)
        c.enableUTP = store.bool(forKey: utp)
        c.requireEncryption = store.bool(forKey: requireEncryption)
        c.anonymousMode = store.bool(forKey: anonymous)
        return c
    }

    static var trackerList: [String] {
        (store.string(forKey: extraTrackers) ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { url in ["udp://", "http://", "https://", "ws://", "wss://"].contains { url.hasPrefix($0) } }
    }
}
