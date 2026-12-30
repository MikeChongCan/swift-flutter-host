import Foundation

/// Shared lookup for portable Foundation and SwiftUI. Read compiled tables before handing a key to
/// Foundation. On swift-corelibs-foundation, retrieving a plural entry as a string can abort.
package enum LocalizedBundle {
    package enum Translation: Equatable {
        case text(String)
        case plural(PluralFormat)

        package func format(locale: Locale? = nil, count: (Int) -> PluralNumber?) -> String {
            switch self {
            case .text(let text): return text
            case .plural(let plural): return plural.resolved(locale: locale, count: count)
            }
        }
    }

    /// Look for a locale's most specific folder, then its script and language folders.
    package static func names(for identifier: String) -> [String] {
        let parts = identifier.prefix { $0 != "@" }.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let first = parts.first else { return [] }
        var codes = [first.lowercased()]
        for part in parts.dropFirst() {
            if part.count == 1 { break }  // ICU locale extensions do not identify resource folders.
            codes.append(part.count == 4 ? part.capitalized : part.uppercased())
        }
        return (1...codes.count).reversed().flatMap { length -> [String] in
            let prefix = codes.prefix(length)
            let tag = prefix.joined(separator: "-")
            return length == 1 ? [tag] : [tag, prefix.joined(separator: "_")]
        }
    }

    /// An explicit resource locale selects a localization even if that localization has no
    /// entry for this key. SwiftUI's app-language lookup also tries the development language.
    package static func translation(
        in bundle: Bundle, key: String, table: String?, locale: Locale?, fallbackForMissingKey: Bool
    ) -> Translation? {
        let root = bundle.resourceURL ?? bundle.bundleURL
        let name = table ?? "Localizable"
        if root.pathExtension == "lproj" {
            let language = root.deletingPathExtension().lastPathComponent
            return compiled(in: root, key: key, table: name, language: language)
        }
        let catalog = catalog(at: root.appendingPathComponent("\(name).xcstrings"))
        var languages = bundle.localizations
        if let catalog {
            languages += catalog.languages
        }
        let preferred = locale.map { names(for: $0.identifier) } ?? bundle.preferredLocalizations
        let candidates = preferred.compactMap { match($0, in: languages) }
        if let language = candidates.first {
            if let found = translation(in: root, key: key, table: name, language: language, catalog: catalog) {
                return found
            }
            if !fallbackForMissingKey { return nil }
        }
        // Corelibs Foundation's developmentLocalization getter traps when the metadata key is missing.
        let declared = bundle.infoDictionary?["CFBundleDevelopmentRegion"] as? String
        let development = declared ?? catalog?.sourceLanguage ?? "en"
        for language in [match(development, in: languages), match("Base", in: languages)].compactMap({ $0 })
        where language != candidates.first {
            if let found = translation(in: root, key: key, table: name, language: language, catalog: catalog) {
                return found
            }
        }
        return compiled(in: root, key: key, table: name, language: development)
    }

    private static func match(_ name: String, in languages: [String]) -> String? {
        if languages.contains(name) { return name }
        let canonical = name.lowercased().replacingOccurrences(of: "_", with: "-")
        return languages.first { $0.lowercased().replacingOccurrences(of: "_", with: "-") == canonical }
    }

    private static func translation(in root: URL, key: String, table: String, language: String, catalog: StringCatalog?) -> Translation? {
        let folder = root.appendingPathComponent("\(language).lproj")
        return compiled(in: folder, key: key, table: table, language: language)
            ?? catalog?.translation(key, language: language)
    }

    private static func compiled(in folder: URL, key: String, table: String, language: String) -> Translation? {
        if let plural = PluralTables.entry(folder.appendingPathComponent("\(table).stringsdict"), key: key, language: language) {
            return .plural(plural)
        }
        let strings = folder.appendingPathComponent("\(table).strings")
        lock.lock()
        defer { lock.unlock() }
        return load(strings, from: &tables) { data in
            (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: String]
        }?[key].map(Translation.text)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var tables: [URL: [String: String]?] = [:]
    nonisolated(unsafe) private static var catalogs: [URL: StringCatalog?] = [:]

    private static func catalog(at url: URL) -> StringCatalog? {
        lock.lock()
        defer { lock.unlock() }
        return load(url, from: &catalogs) { data in
            if let catalog = try? JSONDecoder().decode(StringCatalog.self, from: data), catalog.version == "1.0" {
                return catalog
            }
            NSLog("SwiftUI localization: invalid or unsupported string catalog")
            return nil
        }
    }

    private static func load<Value>(_ url: URL, from cache: inout [URL: Value?], decode: (Data) -> Value?) -> Value? {
        if let cached = cache[url] { return cached }
        let value = (try? Data(contentsOf: url)).flatMap(decode)
        cache[url] = .some(value)
        return value
    }

    package static func forget() {
        lock.lock()
        tables.removeAll()
        catalogs.removeAll()
        lock.unlock()
        PluralTables.forget()
    }
}

/// Xcode compiles String Catalogs to .strings and .stringsdict. SwiftPM on other platforms
/// can also copy a catalog directly into a resource bundle.
private struct StringCatalog: Decodable {
    var version: String
    var sourceLanguage: String
    var strings: [String: Entry]
    private(set) var languages: Set<String> = []

    private enum CodingKeys: String, CodingKey { case version, sourceLanguage, strings }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decode(String.self, forKey: .version)
        sourceLanguage = try fields.decode(String.self, forKey: .sourceLanguage)
        strings = try fields.decode([String: Entry].self, forKey: .strings)
        languages.insert(sourceLanguage)
        for entry in strings.values { languages.formUnion(entry.localizations?.keys.map { $0 } ?? []) }
    }

    struct Entry: Decodable {
        var localizations: [String: Unit]?
    }

    struct Unit: Decodable {
        struct StringUnit: Decodable { var value: String }
        struct Substitution: Decodable { var argNum: Int; var variations: [String: [String: Unit]] }
        var stringUnit: StringUnit?
        var variations: [String: [String: Unit]]?
        var substitutions: [String: Substitution]?

        var value: String? { variations?["device"]?["other"]?.value ?? stringUnit?.value }
        var plurals: [String: String] { variations?["plural"]?.compactMapValues(\.value) ?? [:] }
    }

    func translation(_ key: String, language: String) -> LocalizedBundle.Translation? {
        guard let unit = strings[key]?.localizations?[language] else { return nil }
        return translation(unit, key: key, language: language)
    }

    private func translation(_ unit: Unit, key: String, language: String) -> LocalizedBundle.Translation? {
        if var device = unit.variations?["device"]?["other"] {
            device.substitutions = device.substitutions ?? unit.substitutions
            return translation(device, key: key, language: language)
        }
        let forms = unit.plurals
        if !forms.isEmpty {
            let argument = numericArgument(in: key) ?? forms["other"].flatMap(numericArgument) ?? 0
            let format = argument == 0 ? "%#@value@" : "%\(argument + 1)$#@value@"
            return .plural(PluralFormat(format: format, variables: ["value": forms], language: language))
        }
        if let value = unit.value {
            let variables = unit.substitutions?.compactMapValues { $0.variations["plural"]?.compactMapValues(\.value) } ?? [:]
            if !variables.isEmpty {
                var format = value
                for (name, substitution) in unit.substitutions ?? [:] where substitution.argNum > 0 {
                    format = format.replacingOccurrences(of: "%#@\(name)@", with: "%\(substitution.argNum)$#@\(name)@")
                }
                return .plural(PluralFormat(format: format, variables: variables, language: language))
            }
            return .text(value)
        }
        if unit.variations?.isEmpty == false {
            NSLog("SwiftUI localization: unsupported string catalog variation has no default value")
        }
        return nil
    }

    private func numericArgument(in format: String) -> Int? {
        for spec in PluralFormat.Spec.parse(format) {
            if case .spec(let index, let conversion, _) = spec,
               let type = conversion.last, "dDiuUxXoOfFeEgGaA".contains(type) {
                return index
            }
        }
        return nil
    }
}
