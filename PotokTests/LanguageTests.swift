import Foundation
import Testing
@testable import Potok

@MainActor struct LanguageTests {
    @Test func selectionSurvivesRestartWithoutChangingSystemPreferences() throws {
        let suite = "PotokTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let languages = defaults.stringArray(forKey: "AppleLanguages")
        let app = AppLanguage(defaults: defaults)
        #expect(app.choice == .system)
        app.choice = .spanish
        #expect(AppLanguage(defaults: defaults).choice == .spanish)
        app.choice = .system
        #expect(defaults.object(forKey: Pref.language) == nil)
        #expect(defaults.stringArray(forKey: "AppleLanguages") == languages)
    }

    @Test func switchesLanguagesAndFormatsCounts() throws {
        let suite = "PotokTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppLanguage(defaults: defaults)
        let samples: [(AppLanguage.Choice, String, String, String, String)] = [
            (.spanish, "Pausar", "1 torrent", "2 torrents", "1 de 2 archivos"),
            (.german, "Pausieren", "1 Torrent", "2 Torrents", "1 von 2 Dateien"),
            (.chinese, "暂停", "1 个任务", "2 个任务", "1 / 2 个文件"),
            (.english, "Pause", "1 torrent", "2 torrents", "1 of 2 files"),
        ]
        for (choice, pause, singular, plural, files) in samples {
            app.choice = choice
            #expect(Bundle.main.localizations.contains(choice.rawValue))
            #expect(app.string("Pause") == pause)
            #expect(app.string("\(1) torrents") == singular)
            #expect(app.string("\(2) torrents") == plural)
            let summary = app.string("\("2 MB") selected · \(1) of \(2) files")
            #expect(summary.contains("2 MB") && summary.contains(files))
        }
    }
}
