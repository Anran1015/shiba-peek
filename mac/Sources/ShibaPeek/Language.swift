import Foundation

enum LanguagePreference: String {
    case system
    case english = "en"
    case chinese = "zh"
}

extension Notification.Name {
    static let shibaLanguageDidChange = Notification.Name("ShibaPeekLanguageDidChange")
}

/// A launch override is transient. Only a menu selection changes the saved preference.
final class AppLanguageSettings {
    static let preferenceKey = "petLanguage"
    private let defaults: UserDefaults
    private let systemLanguages: () -> [String]
    private let lock = NSLock()
    private var choice: LanguagePreference
    private var resolved: LanguagePreference

    init(defaults: UserDefaults, arguments: [String], systemLanguages: @escaping () -> [String]) {
        self.defaults = defaults
        self.systemLanguages = systemLanguages
        let saved = defaults.string(forKey: Self.preferenceKey).flatMap(LanguagePreference.init(rawValue:)) ?? .system
        if let index = arguments.firstIndex(of: "--lang"), index + 1 < arguments.count,
           let override = LanguagePreference(rawValue: arguments[index + 1]), override != .system {
            choice = override
        } else {
            choice = saved
        }
        resolved = choice == .system ? Self.match(systemLanguages()) : choice
    }

    var preference: LanguagePreference { lock.withLock { choice } }
    var language: LanguagePreference { lock.withLock { resolved } }

    func select(_ value: LanguagePreference) {
        lock.withLock {
            choice = value
            resolved = value == .system ? Self.match(systemLanguages()) : value
            if value == .system { defaults.removeObject(forKey: Self.preferenceKey) }
            else { defaults.set(value.rawValue, forKey: Self.preferenceKey) }
        }
    }

    func refreshSystemLanguage() -> Bool {
        lock.withLock {
            guard choice == .system else { return false }
            let current = Self.match(systemLanguages())
            guard current != resolved else { return false }
            resolved = current
            return true
        }
    }

    private static func match(_ identifiers: [String]) -> LanguagePreference {
        for identifier in identifiers {
            let language = identifier.lowercased().prefix { $0 != "-" && $0 != "_" }
            if language == "zh" { return .chinese }
            if language == "en" { return .english }
        }
        return .english
    }
}

enum AppLanguage {
    private static let settings = AppLanguageSettings(defaults: .standard, arguments: CommandLine.arguments) {
        UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
    }
    private static let localeObserver = NotificationCenter.default.addObserver(
        forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: .main
    ) { _ in
        if settings.refreshSystemLanguage() { NotificationCenter.default.post(name: .shibaLanguageDidChange, object: nil) }
    }

    static var preference: LanguagePreference { _ = localeObserver; return settings.preference }
    static var language: LanguagePreference { _ = localeObserver; return settings.language }

    @MainActor static func select(_ value: LanguagePreference) {
        settings.select(value)
        NotificationCenter.default.post(name: .shibaLanguageDidChange, object: nil)
    }
}

enum L10n {
    static func text(_ chinese: String, _ english: String) -> String {
        AppLanguage.language == .chinese ? chinese : english
    }
}
