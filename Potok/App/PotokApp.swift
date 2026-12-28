import SwiftUI

@main
struct PotokApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage(Pref.menuBar) private var showMenuBar = true

    var body: some Scene {
        Window("Potok", id: "main") {
            RootView()
                .environment(delegate.store)
                .modifier(Translated())
                .frame(minWidth: 780, minHeight: 460)
        }
        .defaultSize(width: 1180, height: 740)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(store: delegate.store) }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarView().environment(delegate.store).modifier(Translated())
        } label: {
            MenuBarLabel(store: delegate.store).modifier(Translated())
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView().environment(delegate.store).modifier(Translated()) }
    }
}

private struct Translated: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.locale, AppLanguage.shared.locale)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: TorrentStore
    private var pasteMonitor: Any?
    static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    override init() {
        Pref.registerDefaults()
        store = TorrentStore()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTesting else { return }
        Notifications.setUp()
        store.start()

        // ⌘V anywhere outside a text field opens whatever torrent link is on the clipboard.
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [store] event in
            // Key code 9 is the V key, whatever the keyboard layout says.
            guard event.keyCode == 9, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return event }
            let handled = MainActor.assumeIsolated {
                guard !(NSApp.keyWindow?.firstResponder is NSText), NSApp.keyWindow?.attachedSheet == nil,
                      let text = NSPasteboard.general.string(forType: .string) else { return false }
                store.paste(text)
                return true
            }
            return handled ? nil : event
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        store.open(urls.compactMap(Link.init(url:)))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Self.isTesting else { return .terminateNow }
        store.shutdown { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

struct AppCommands: Commands {
    let store: TorrentStore
    @AppStorage(Pref.slowMode) private var slowMode = false
    @AppStorage(Pref.inspector) private var showInspector = true

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(AppLanguage.shared.string("Open Torrent…"), systemImage: "folder") { OpenPanel.run(store) }.keyboardShortcut("o")
            Button(AppLanguage.shared.string("Add Link…"), systemImage: "link") {
                store.showMainWindow?()
                store.isEnteringLink = true
            }.keyboardShortcut("l")
        }
        CommandGroup(replacing: .help) {
            SwiftUI.Link(AppLanguage.shared.string("Potok Support"), destination: URL(string: "https://github.com/pavel-sturov/potok/blob/main/SUPPORT.md")!)
            SwiftUI.Link(AppLanguage.shared.string("Privacy Policy"), destination: URL(string: "https://github.com/pavel-sturov/potok/blob/main/PRIVACY.md")!)
        }
        CommandGroup(after: .sidebar) {
            Toggle(AppLanguage.shared.string("Show Details"), systemImage: "sidebar.right", isOn: $showInspector).keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            ForEach(Array(LibraryFilter.allCases.enumerated()), id: \.element) { i, f in
                Button(f.title) { store.filter = f }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
        }
        CommandMenu(AppLanguage.shared.string("Torrent")) {
            let selected = store.selected
            Button(AppLanguage.shared.string(selected.contains(where: \.isRunning) ? "Pause" : "Resume"), systemImage: selected.contains(where: \.isRunning) ? "pause" : "play") {
                store.toggle(selected)
            }.keyboardShortcut("p").disabled(selected.isEmpty)
            Button(AppLanguage.shared.string("Pause All"), systemImage: "pause.circle") { store.engine.pause(store.torrents.filter(\.isRunning).map(\.id)) }
            Button(AppLanguage.shared.string("Resume All"), systemImage: "play.circle") { store.engine.resume(store.torrents.filter { !$0.isRunning && !$0.isComplete }.map(\.id)) }
            Divider()
            Button(AppLanguage.shared.string("Show in Finder"), systemImage: "folder") { store.reveal(selected) }.keyboardShortcut("r").disabled(selected.isEmpty)
            Button(AppLanguage.shared.string("Copy Magnet Link"), systemImage: "link") { store.copyMagnets(selected) }
                .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(selected.isEmpty)
            Button(AppLanguage.shared.string("Find More Peers"), systemImage: "antenna.radiowaves.left.and.right") { store.engine.reannounce(selected.map(\.id)) }
                .disabled(selected.isEmpty)
            Button(AppLanguage.shared.string("Verify Files"), systemImage: "checkmark.shield") { store.engine.recheck(selected.map(\.id)) }.disabled(selected.isEmpty)
            Divider()
            Toggle(AppLanguage.shared.string("Slow Mode"), systemImage: "tortoise", isOn: $slowMode).keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Button(AppLanguage.shared.string("Remove…"), systemImage: "trash") { store.removalCandidates = selected }
                .keyboardShortcut(.delete).disabled(selected.isEmpty)
        }
    }
}

enum OpenPanel {
    static func run(_ store: TorrentStore) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.torrent]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        store.open(panel.urls.map(Link.torrentFile))
    }
}
