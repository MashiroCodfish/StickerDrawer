import Foundation
import Combine

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    private static let key = "appLanguage"

    var id: String { rawValue }

    var resolvedCode: String {
        switch self {
        case .zhHans: return "zh-Hans"
        case .en: return "en"
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
            return preferred.hasPrefix("zh") ? "zh-Hans" : "en"
        }
    }

    var locale: Locale {
        switch self {
        case .system: return .autoupdatingCurrent
        case .zhHans: return Locale(identifier: "zh-Hans")
        case .en: return Locale(identifier: "en")
        }
    }

    func displayName(in active: AppLanguage = AppLanguage.current) -> String {
        switch self {
        case .system: return L10n.string("language.system", language: active)
        case .zhHans: return L10n.string("language.zhHans", language: active)
        case .en: return L10n.string("language.en", language: active)
        }
    }

    static var current: AppLanguage {
        get {
            let raw = StickerLibrary.sharedDefaults?.string(forKey: key)
                ?? UserDefaults.standard.string(forKey: key)
            return raw.flatMap(AppLanguage.init(rawValue:)) ?? .system
        }
        set {
            StickerLibrary.sharedDefaults?.set(newValue.rawValue, forKey: key)
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }
}

enum L10n {
    private static func bundle(for language: AppLanguage) -> Bundle {
        let code = language.resolvedCode
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let localized = Bundle(path: path) {
            return localized
        }
        return .main
    }

    static func string(_ key: String, language: AppLanguage = AppLanguage.current) -> String {
        NSLocalizedString(key, tableName: nil, bundle: bundle(for: language), value: key, comment: "")
    }

    static func format(_ key: String, _ args: CVarArg..., language: AppLanguage = AppLanguage.current) -> String {
        String(format: string(key, language: language), locale: language.locale, arguments: args)
    }
}

@MainActor
final class LanguageStore: ObservableObject {
    @Published private var stored: AppLanguage

    var language: AppLanguage {
        get { stored }
        set {
            guard newValue != stored else { return }
            AppLanguage.current = newValue
            stored = newValue
        }
    }

    init() {
        stored = AppLanguage.current
    }
}
