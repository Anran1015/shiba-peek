import Foundation
import Testing
@testable import ShibaPeek

struct LanguageTests {
    @Test func launchOverrideIsTransientAndAChoiceInTheMenuWins() throws {
        let suite = "shiba-language-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func launch(_ arguments: [String] = []) -> AppLanguageSettings {
            AppLanguageSettings(defaults: defaults, arguments: arguments) { ["zh-Hans-CN"] }
        }
        let first = launch()
        #expect(first.preference == .system && first.language == .chinese)
        first.select(.chinese)
        let english = launch(["--lang", "en"])
        #expect(english.preference == .english && english.language == .english)
        #expect(launch().preference == .chinese)
        english.select(.system)
        #expect(english.preference == .system && english.language == .chinese)
        #expect(defaults.object(forKey: AppLanguageSettings.preferenceKey) == nil)
        let chinese = launch(["--lang", "zh"])
        chinese.select(.english)
        #expect(chinese.language == .english && launch().preference == .english)
        for malformed in [["--lang"], ["--lang", "invalid"], ["--lang", "system"]] {
            #expect(launch(malformed).language == .english)
        }
    }

    @Test func followsMacLanguageOrderAndFallsBackToEnglish() throws {
        let suite = "shiba-system-language-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var languages = ["ja", "en-GB", "zh-Hant"]
        let settings = AppLanguageSettings(defaults: defaults, arguments: []) { languages }
        #expect(settings.language == .english)
        languages = ["ja", "zh_Hans_CN", "en"]
        #expect(settings.refreshSystemLanguage() && settings.language == .chinese)
        #expect(!settings.refreshSystemLanguage())
        languages = ["fr-FR", "de"]
        #expect(settings.refreshSystemLanguage() && settings.language == .english)
        settings.select(.chinese)
        #expect(!settings.refreshSystemLanguage() && settings.language == .chinese)
    }
}
