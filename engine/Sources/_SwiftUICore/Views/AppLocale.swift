import Foundation
import SwiftUIPortability

/// The locale selected by the app or its host on platforms where Foundation does not follow the user.
public enum _AppLocale {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var selectedLocale: Locale?
    nonisolated(unsafe) private static var packBundles: [Bundle] = []

    public static var locale: Locale? {
        lock.withLock { selectedLocale }
    }

    static var lprojNames: [String] { locale.map { LocalizedBundle.names(for: $0.identifier) } ?? [] }
    static var current: Locale { locale ?? .current }

    /// Sets the default locale. An explicit environment locale can still select a separate view's language.
    public static func set(identifier: String) {
        let current = Locale(identifier: identifier)
        lock.withLock { selectedLocale = current }
        #if !canImport(ObjectiveC)
        _StringLocalization.configure(locale: current) { bundle, key, table, locale in
            find(bundle, key: key, table: table, locale: locale)
        }
        #endif
    }

    /// Back to Foundation's locale (tests).
    static func clear() {
        lock.withLock { selectedLocale = nil }
        #if !canImport(ObjectiveC)
        _StringLocalization.configure(locale: nil, resolve: nil)
        #endif
        LocalizedBundle.forget()
    }

    /// The downloaded bundles to ask before the main bundle, in priority order.
    @MainActor public static func _setPackBundles(_ bundles: [Bundle]) {
        lock.withLock { packBundles = bundles }
        LocalizedBundle.forget()
        LocalizedTextResolver.forgetTranslations()
    }

    typealias Translation = LocalizedBundle.Translation

    static func find(_ bundle: Bundle, key: String, table: String?, locale: Locale? = nil) -> Translation? {
        let appLocale = self.locale
        let selected = locale ?? appLocale
        if bundle.bundleURL == Bundle.main.bundleURL,
           locale == nil || appLocale == nil || locale?.language.languageCode == appLocale?.language.languageCode {
            for pack in lock.withLock({ packBundles }) {
                if let value = find(in: pack, key: key, table: table, locale: selected, fallbackForMissingKey: false) {
                    return value
                }
            }
        }
        return find(in: bundle, key: key, table: table, locale: selected, fallbackForMissingKey: locale == nil)
    }

    private static func find(
        in bundle: Bundle, key: String, table: String?, locale: Locale?, fallbackForMissingKey: Bool
    ) -> Translation? {
        if let translated = LocalizedBundle.translation(
            in: bundle, key: key, table: table, locale: locale, fallbackForMissingKey: fallbackForMissingKey
        ) {
            return translated
        }
        #if canImport(ObjectiveC)
        // Apple bundles can also locate resources outside the standard .lproj folders.
        if locale == nil || fallbackForMissingKey {
            let missing = "\u{0}missing"
            let value = bundle.localizedString(forKey: key, value: missing, table: table)
            if value != missing { return .text(value) }
        }
        #endif
        return nil
    }
}
