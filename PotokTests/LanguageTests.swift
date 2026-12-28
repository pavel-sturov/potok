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
        for choice in AppLanguage.Choice.allCases where choice != .system {
            app.choice = choice
            #expect(AppLanguage(defaults: defaults).choice == choice)
        }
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
            (.russian, "Приостановить", "1 торрент", "2 торрента", "1 из 2 файлов"),
            (.english, "Pause", "1 torrent", "2 torrents", "1 of 2 files"),
        ]
        #expect(Set(samples.map { $0.0 }) == Set(AppLanguage.Choice.allCases).subtracting([.system]))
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

    @Test func russianPluralFormsAndLanguagePicker() throws {
        let suite = "PotokTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppLanguage(defaults: defaults)
        app.choice = .russian
        #expect(app.choice.nativeName == "Русский")
        #expect(app.string("Language") == "Язык")
        #expect(app.string("System Default") == "Как в системе")
        for (count, noun) in [(0, "торрентов"), (5, "торрентов"), (11, "торрентов"),
                              (12, "торрентов"), (21, "торрент"), (22, "торрента")] {
            #expect(app.string("\(count) torrents") == "\(count) \(noun)")
        }
    }
}
