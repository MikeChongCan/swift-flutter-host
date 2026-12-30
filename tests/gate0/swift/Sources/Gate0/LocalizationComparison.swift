import Foundation
#if canImport(SwiftUIPortability)
import SwiftUIPortability
#endif

enum LocalizationComparison {
    static func makeBundle() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("localization-\(UUID().uuidString).bundle")
        try writeBundle(at: root)
        return root
    }

    static func writeBundle(at root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            try catalog.write(to: root.appendingPathComponent("Localizable.xcstrings"), atomically: true, encoding: .utf8)
            // The direct String initializer reads the app's language. Give it an English-only
            // table so the comparison stays reproducible with any handset language.
            if var direct = try JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any],
               let strings = direct["strings"] as? [String: [String: Any]] {
                direct["strings"] = strings.filter { ["Topic", "Decimal"].contains($0.key) }.mapValues { entry in
                    var entry = entry
                    let localizations = entry["localizations"] as? [String: Any]
                    entry["localizations"] = localizations?.filter { $0.key == "en" }
                    return entry
                }
                try JSONSerialization.data(withJSONObject: direct, options: [.sortedKeys])
                    .write(to: root.appendingPathComponent("Direct.xcstrings"))
            }
            let info = [
                "CFBundleIdentifier": "dev.gate.localization",
                "CFBundlePackageType": "BNDL",
                "CFBundleDevelopmentRegion": "en",
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: root.appendingPathComponent("Info.plist"))
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    static func samples(in bundle: Bundle) -> [String: String] {
        let german = Locale(identifier: "de")
        let english = Locale(identifier: "en")
        let frenchCanada = Locale(identifier: "fr_CA")
        let czech = Locale(identifier: "cs")
        let japanese = Locale(identifier: "ja_JP")
        let url = bundle.bundleURL
        func topic(_ tag: String) -> String {
            String(localized: LocalizedStringResource("Topic", defaultValue: "Default", locale: Locale(identifier: tag), bundle: .atURL(url)))
        }
        func whole(_ number: Int, _ locale: Locale) -> String {
            String(localized: LocalizedStringResource("Whole", defaultValue: "\(number)", locale: locale, bundle: .atURL(url)))
        }
        func decimal(_ number: Double, _ locale: Locale) -> String {
            String(localized: LocalizedStringResource("Decimal", defaultValue: "\(number, specifier: "%.1f")", locale: locale, bundle: .atURL(url)))
        }
        func inventory(_ number: Int) -> String {
            let location = "Depot"
            return String(localized: LocalizedStringResource("Inventory", defaultValue: "\(number) in \(location)", locale: Locale(identifier: "en"), bundle: .atURL(url)))
        }
        var resource = LocalizedStringResource("Topic", defaultValue: "Default", locale: german, bundle: .atURL(url))
        resource.locale = frenchCanada
        let fraction = 0.5
        return [
            "direct-language": String(localized: "Topic", defaultValue: "Default", table: "Direct", bundle: bundle, locale: german),
            "direct-plural": String(localized: "Decimal", defaultValue: "\(fraction, specifier: "%.1f")", table: "Direct", bundle: bundle, locale: frenchCanada),
            "resource-en": topic("en"),
            "resource-de": topic("de"),
            "resource-region-fallback": topic("de-CH"),
            "resource-fr-ca": topic("fr_CA"),
            "resource-missing-key": topic("cs"),
            "resource-unavailable-language": topic("ja_JP"),
            "resource-mutated-locale": String(localized: resource),
            "resource-same-as-key": String(localized: LocalizedStringResource("Same", defaultValue: "Default", locale: german, bundle: .atURL(url))),
            "resource-missing-bundle": String(localized: LocalizedStringResource("Topic", defaultValue: "Default", locale: german, bundle: .atURL(url.appendingPathComponent("Absent.bundle")))),
            "whole-zero": whole(0, japanese),
            "whole-one": whole(1, english),
            "whole-other": whole(2, english),
            "whole-czech-few": whole(4, czech),
            "whole-fallback-rules": whole(1, japanese),
            "decimal-zero": decimal(0, english),
            "decimal-base": decimal(0.5, english),
            "decimal-french": decimal(0.5, frenchCanada),
            "decimal-czech": decimal(1.1, czech),
            "decimal-integral": decimal(1, czech),
            "substitution-without-count": inventory(1),
            "substitution-with-count": inventory(3),
            "device-other": String(localized: LocalizedStringResource("Screen", defaultValue: "Default", locale: Locale(identifier: "en"), bundle: .atURL(url))),
        ]
    }

    static let catalog = """
    {
      "sourceLanguage": "en",
      "strings": {
        "Topic": {
          "localizations": {
            "en": {"stringUnit": {"state": "translated", "value": "English"}},
            "de": {"stringUnit": {"state": "translated", "value": "Deutsch"}},
            "fr": {"stringUnit": {"state": "translated", "value": "Français"}}
          }
        },
        "Same": {
          "localizations": {
            "de": {"stringUnit": {"state": "translated", "value": "Same"}}
          }
        },
        "Whole": {
          "localizations": {
            "en": {"variations": {"plural": {
              "zero": {"stringUnit": {"state": "translated", "value": "zero %lld"}},
              "one": {"stringUnit": {"state": "translated", "value": "one %lld"}},
              "few": {"stringUnit": {"state": "translated", "value": "few %lld"}},
              "other": {"stringUnit": {"state": "translated", "value": "other %lld"}}
            }}},
            "cs": {"variations": {"plural": {
              "zero": {"stringUnit": {"state": "translated", "value": "zero %lld"}},
              "one": {"stringUnit": {"state": "translated", "value": "one %lld"}},
              "few": {"stringUnit": {"state": "translated", "value": "few %lld"}},
              "other": {"stringUnit": {"state": "translated", "value": "other %lld"}}
            }}}
          }
        },
        "Decimal": {
          "localizations": {
            "en": {"variations": {"plural": {
              "zero": {"stringUnit": {"state": "translated", "value": "zero %.1f"}},
              "one": {"stringUnit": {"state": "translated", "value": "one %.1f"}},
              "few": {"stringUnit": {"state": "translated", "value": "few %.1f"}},
              "many": {"stringUnit": {"state": "translated", "value": "many %.1f"}},
              "other": {"stringUnit": {"state": "translated", "value": "other %.1f"}}
            }}},
            "fr": {"variations": {"plural": {
              "one": {"stringUnit": {"state": "translated", "value": "one %.1f"}},
              "other": {"stringUnit": {"state": "translated", "value": "other %.1f"}}
            }}},
            "cs": {"variations": {"plural": {
              "zero": {"stringUnit": {"state": "translated", "value": "zero %.1f"}},
              "one": {"stringUnit": {"state": "translated", "value": "one %.1f"}},
              "few": {"stringUnit": {"state": "translated", "value": "few %.1f"}},
              "many": {"stringUnit": {"state": "translated", "value": "many %.1f"}},
              "other": {"stringUnit": {"state": "translated", "value": "other %.1f"}}
            }}}
          }
        },
        "Inventory": {
          "localizations": {
            "en": {
              "stringUnit": {"state": "translated", "value": "%1$#@items@ in %2$@"},
              "substitutions": {
                "items": {
                  "argNum": 1,
                  "formatSpecifier": "lld",
                  "variations": {"plural": {
                    "one": {"stringUnit": {"state": "translated", "value": "one item"}},
                    "other": {"stringUnit": {"state": "translated", "value": "%lld items"}}
                  }}
                }
              }
            }
          }
        },
        "Screen": {
          "localizations": {
            "en": {"variations": {"device": {
              "mac": {"stringUnit": {"state": "translated", "value": "Desktop"}},
              "other": {"stringUnit": {"state": "translated", "value": "Screen"}}
            }}}
          }
        }
      },
      "version": "1.0"
    }
    """
}
