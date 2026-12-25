import Foundation

/// Thread-safe localization runtime for DiscDeckCore and DiscDeckApp.
///
/// Works seamlessly across packaged `DiscDeck.app` bundles (`Contents/Resources/*.lproj`),
/// SwiftPM `swift run` builds (`DiscDeck_DiscDeckCore.bundle`), and standalone test harnesses
/// without calling fatal resource-bundle accessors.
public enum L10n {
    /// All languages shipped by DiscDeck (English first as the canonical fallback).
    public static let supportedLanguages: [String] = [
        "en",
        "zh-Hans",
        "zh-Hant",
        "ja",
        "ko",
        "de",
        "fr",
        "es",
        "pt-BR",
        "ru"
    ]

    private final class BundleAnchor: NSObject {}

    private static let lock = NSLock()
    private static let missingSentinel = "\u{0000}__DISCDECK_L10N_MISSING__\u{0000}"
    @TaskLocal private static var taskLanguageOverride: String?
    nonisolated(unsafe) private static var overrideLanguageCode: String?
    nonisolated(unsafe) private static var cachedDefaultLanguage: String?
    nonisolated(unsafe) private static var localeObserverInstalled = false
    nonisolated(unsafe) private static var cachedBaseBundle: Bundle?
    nonisolated(unsafe) private static var cachedBaseResolved = false
    nonisolated(unsafe) private static var cachedLanguageBundles: [String: Bundle] = [:]

    /// Explicitly overrides the active language process-wide (primarily for tests or previews). Pass `nil` to restore system preference.
    public static func setOverrideLanguage(_ code: String?) {
        lock.withLock {
            overrideLanguageCode = code
        }
    }

    /// Executes `body` with a task-local active language override (safe under concurrent tasks).
    @discardableResult
    public static func withLanguage<T>(_ code: String?, perform body: () throws -> T) rethrows -> T {
        try $taskLanguageOverride.withValue(code, operation: body)
    }

    /// Async counterpart to `withLanguage(_:perform:)` using task-local isolation.
    @discardableResult
    public static func withLanguage<T>(_ code: String?, perform body: () async throws -> T) async rethrows -> T {
        try await $taskLanguageOverride.withValue(code, operation: body)
    }

    /// Active language code resolved from task-local override, process override, `DISCDECK_LANG`, or cached macOS user preferences.
    public static var activeLanguage: String {
        if let scoped = taskLanguageOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !scoped.isEmpty {
            return matchSupportedLanguage(for: [scoped])
        }
        return lock.withLock {
            if let explicit = overrideLanguageCode?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return matchSupportedLanguage(for: [explicit])
            }
            if let cached = cachedDefaultLanguage {
                return cached
            }
            if !localeObserverInstalled {
                localeObserverInstalled = true
                _ = NotificationCenter.default.addObserver(
                    forName: NSLocale.currentLocaleDidChangeNotification,
                    object: nil,
                    queue: nil
                ) { _ in
                    lock.withLock { cachedDefaultLanguage = nil }
                }
            }
            let resolved: String
            if let env = ProcessInfo.processInfo.environment["DISCDECK_LANG"]?
                .trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
                resolved = matchSupportedLanguage(for: [env])
            } else {
                resolved = matchSupportedLanguage(for: Locale.preferredLanguages)
            }
            cachedDefaultLanguage = resolved
            return resolved
        }
    }

    /// True when the active localization is Simplified or Traditional Chinese.
    public static var isChineseLocale: Bool {
        let lang = activeLanguage
        return lang == "zh-Hans" || lang == "zh-Hant"
    }

    /// Returns the base resource bundle containing `<lang>.lproj/Localizable.strings`, if available.
    public static var resourceBundle: Bundle? {
        lock.withLock {
            if cachedBaseResolved {
                return cachedBaseBundle
            }
            let found = discoverBaseResourceBundle()
            cachedBaseBundle = found
            cachedBaseResolved = true
            return found
        }
    }

    /// Returns the `.lproj` bundle for a specific language code (e.g. `"en"`, `"zh-Hans"`, `"ja"`), if bundled.
    public static func bundle(forLanguage code: String) -> Bundle? {
        guard let base = resourceBundle else { return nil }
        return lock.withLock {
            if let existing = cachedLanguageBundles[code] {
                return existing
            }
            if let path = base.path(forResource: code, ofType: "lproj")
                ?? base.path(forResource: code.lowercased(), ofType: "lproj"),
               let localized = Bundle(path: path) {
                cachedLanguageBundles[code] = localized
                return localized
            }
            return nil
        }
    }

    /// Looks up a localized string for `key`, falling back to English (`en.lproj`) and finally `defaultValue` or `key`.
    public static func tr(_ key: String, default defaultValue: String? = nil) -> String {
        let lang = activeLanguage
        if let value = lookup(key, inLanguage: lang) {
            return value
        }
        if lang != "en", let english = lookup(key, inLanguage: "en") {
            return english
        }
        return defaultValue ?? key
    }

    /// Looks up a localized format template for `key` and formats it using the active locale.
    public static func fmt(_ key: String, _ args: CVarArg...) -> String {
        let template = tr(key)
        return String(format: template, locale: Locale(identifier: activeLanguage), arguments: args)
    }

    private static func lookup(_ key: String, inLanguage code: String) -> String? {
        guard let langBundle = bundle(forLanguage: code) else { return nil }
        let value = langBundle.localizedString(forKey: key, value: missingSentinel, table: "Localizable")
        return value == missingSentinel ? nil : value
    }

    private static func matchSupportedLanguage(for preferences: [String]) -> String {
        for pref in preferences {
            let normalized = pref.lowercased().replacingOccurrences(of: "_", with: "-")
            if normalized == "zh-hant" || normalized.hasPrefix("zh-hant-")
                || normalized.hasPrefix("zh-tw") || normalized.hasPrefix("zh-hk") || normalized.hasPrefix("zh-mo") {
                return "zh-Hant"
            }
            if normalized == "zh" || normalized == "zh-hans" || normalized.hasPrefix("zh-") {
                return "zh-Hans"
            }
            if normalized == "pt" || normalized.hasPrefix("pt-") { return "pt-BR" }
            if normalized == "ja" || normalized.hasPrefix("ja-") { return "ja" }
            if normalized == "ko" || normalized.hasPrefix("ko-") { return "ko" }
            if normalized == "de" || normalized.hasPrefix("de-") { return "de" }
            if normalized == "fr" || normalized.hasPrefix("fr-") { return "fr" }
            if normalized == "es" || normalized.hasPrefix("es-") { return "es" }
            if normalized == "ru" || normalized.hasPrefix("ru-") { return "ru" }
            if normalized == "en" || normalized.hasPrefix("en-") { return "en" }
        }
        return "en"
    }

    private static func discoverBaseResourceBundle() -> Bundle? {
        let bundleName = "DiscDeck_DiscDeckCore.bundle"

        func hasLocalizations(_ bundle: Bundle) -> Bool {
            bundle.path(forResource: "en", ofType: "lproj") != nil
                || bundle.path(forResource: "Localizable", ofType: "strings") != nil
        }

        // 1. Packaged macOS .app bundle (`Contents/Resources/*.lproj`)
        if hasLocalizations(Bundle.main) {
            return Bundle.main
        }

        // 2. Embedded SwiftPM resource bundle inside `Contents/Resources/` or bundle root
        var candidateURLs: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidateURLs.append(resURL.appendingPathComponent(bundleName))
        }
        candidateURLs.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))

        // 3. Sibling / parent directories of executable (covers `swift run`, `DiscDeckSelfTest`, `scripts/check-app-state.sh`)
        if let execURL = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let execDir = execURL.deletingLastPathComponent()
            candidateURLs.append(execDir.appendingPathComponent(bundleName))
            candidateURLs.append(execDir.deletingLastPathComponent().appendingPathComponent(bundleName))
        }

        // 4. Relative to BundleAnchor (e.g. when embedded in an XCTest or helper host)
        let anchorBundle = Bundle(for: BundleAnchor.self)
        if hasLocalizations(anchorBundle) {
            return anchorBundle
        }
        candidateURLs.append(anchorBundle.bundleURL.appendingPathComponent(bundleName))
        candidateURLs.append(anchorBundle.bundleURL.deletingLastPathComponent().appendingPathComponent(bundleName))

        for url in candidateURLs {
            if let bundle = Bundle(url: url), hasLocalizations(bundle) {
                return bundle
            }
        }
        return nil
    }
}
