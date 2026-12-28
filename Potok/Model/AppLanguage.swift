import Foundation
import Observation

/// Shared by SwiftUI scenes and by AppKit panels and notifications outside the view tree.
@Observable
final class AppLanguage {
    enum Choice: String, CaseIterable {
        case system
        case english = "en"
        case chinese = "zh-Hans"
        case spanish = "es"
        case german = "de"
        case russian = "ru"

        var locale: Locale {
            self == .system ? .autoupdatingCurrent : Locale(identifier: rawValue)
        }

        /// Keep each language recognizable even if the current one is unfamiliar.
        var nativeName: String {
            locale.localizedString(forIdentifier: rawValue)?.capitalized(with: locale) ?? rawValue
        }
    }

    static let shared = AppLanguage(defaults: Pref.store)

    private let defaults: UserDefaults
    var choice: Choice {
        didSet {
            if choice == .system { defaults.removeObject(forKey: Pref.language) }
            else { defaults.set(choice.rawValue, forKey: Pref.language) }
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        choice = defaults.string(forKey: Pref.language).flatMap(Choice.init(rawValue:)) ?? .system
    }

    var locale: Locale { choice.locale }

    func string(_ resource: LocalizedStringResource) -> String {
        var localized = resource
        localized.locale = locale
        return String(localized: localized)
    }
}
