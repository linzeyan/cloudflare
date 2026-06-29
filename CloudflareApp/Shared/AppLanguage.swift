import Foundation
import SwiftUI

/// User-selectable UI language. `system` follows the device setting. Applied at
/// the root via `.environment(\.locale,)`, which re-localizes SwiftUI `Text`
/// built from string literals without an app restart.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHant = "zh-Hant"
    case english = "en"

    var id: String { rawValue }

    static let storageKey = "appLanguage"

    /// Shown in the picker. Languages use their own endonym; only "System" localizes.
    var label: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .zhHant: "繁體中文"
        case .english: "English"
        }
    }

    /// Locale to apply, or nil to follow the device.
    var locale: Locale? {
        switch self {
        case .system: nil
        case .zhHant: Locale(identifier: "zh-Hant")
        case .english: Locale(identifier: "en")
        }
    }

    /// The current selection read straight from storage, for non-SwiftUI call
    /// sites (e.g. error strings built with `String(localized:locale:)`).
    static var current: AppLanguage {
        guard let raw = UserDefaults.standard.string(forKey: storageKey),
              let language = AppLanguage(rawValue: raw) else { return .system }
        return language
    }

    /// Locale to pass to `String(localized:locale:)` so those strings follow the
    /// in-app choice rather than only the device language.
    static var lookupLocale: Locale {
        current.locale ?? .current
    }
}
