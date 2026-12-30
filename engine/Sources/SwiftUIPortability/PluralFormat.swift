import Foundation
#if canImport(CPluralRules)
import CPluralRules
#endif

// swift-corelibs-foundation can stop the app if Bundle.localizedString retrieves a .stringsdict entry
// as a plain string. Read the dictionary and select its form before calling String(format:).

/// CLDR's cardinal plural rules for whole numbers: "zero", "one", "two", "few", "many" or "other".
package enum PluralNumber: ExpressibleByIntegerLiteral {
    case signed(Int64)
    case unsigned(UInt64)
    case decimal(Double)

    package init(integerLiteral value: Int64) { self = .signed(value) }

    var wholeMagnitude: UInt64? {
        switch self {
        case .signed(let value): return value.magnitude
        case .unsigned(let value): return value
        case .decimal: return nil
        }
    }

    var spelling: String {
        switch self {
        case .signed(let value): return String(value)
        case .unsigned(let value): return String(value)
        case .decimal(let value): return String(value)
        }
    }
}

package enum PluralRules {
    /// The category of `count` in `language` ("ru", "pt-BR", "pt_PT", "zh-Hans"); "other" for a language without rules.
    package static func category(_ count: Int64, language: String) -> String {
        category(.signed(count), language: language)
    }

    static func category(_ count: PluralNumber, language: String) -> String {
        if let whole = count.wholeMagnitude, let rule = rules[code(language)] { return rule.category(whole) }
        #if canImport(CPluralRules)
        var result = [UInt16](repeating: 0, count: 8)
        let length = sf_plural_category(language, count.spelling, &result, Int32(result.count))
        if length > 0 { return String(decoding: result.prefix(Int(length)), as: UTF16.self) }
        #endif
        if case .decimal(let value) = count, let whole = Int64(exactly: value) {
            return (rules[code(language)] ?? .other).category(whole.magnitude)
        }
        return "other"
    }

    /// The code the rules are listed under: the language, plus the region where it changes them (Portugal).
    static func code(_ language: String) -> String {
        let parts = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let first = parts.first.map(String.init) else { return "" }
        if first == "pt", parts.count > 1, parts[1] == "pt" { return "pt_pt" }
        return first
    }

    enum Rule {
        /// No plural forms.
        case other
        /// one: 1.
        case one
        /// one: 0 and 1.
        case zeroOne
        /// one: 0 and 1; many: whole millions (fr, pt).
        case zeroOneMillions
        /// one: 1; many: whole millions (es, it, ca, pt-PT).
        case oneMillions
        /// one: ends in 1 but not 11 (is, mk).
        case endsInOne
        /// one: 1, 2, 3 and anything not ending in 4, 6 or 9 (fil).
        case filipino
        /// one: 1; two: 2.
        case oneTwo
        /// one, few, many: ru, uk, be.
        case eastSlavic
        /// one, few, many: pl.
        case polish
        /// one: 1; few: 2–4 (cs, sk).
        case czech
        /// one, few: hr, sr, bs.
        case southSlavic
        /// one, two, few by the last two digits (sl).
        case slovenian
        /// one, few (lt).
        case lithuanian
        /// zero, one (lv).
        case latvian
        /// one, few (ro).
        case romanian
        /// zero, one, two, few, many (ar).
        case arabic
        /// one, two, few, many (ga).
        case irish
        /// zero, one, two, few, many (cy).
        case welsh
        /// one, two, few, many (mt).
        case maltese
        /// one: 1; two: 2 (he, whole numbers).
        case hebrew

        func category(_ n: UInt64) -> String {
            let n10 = n % 10, n100 = n % 100
            switch self {
            case .other: return "other"
            case .one: return n == 1 ? "one" : "other"
            case .zeroOne: return n <= 1 ? "one" : "other"
            case .zeroOneMillions:
                if n <= 1 { return "one" }
                return n % 1_000_000 == 0 ? "many" : "other"
            case .oneMillions:
                if n == 1 { return "one" }
                return n != 0 && n % 1_000_000 == 0 ? "many" : "other"
            case .endsInOne: return n10 == 1 && n100 != 11 ? "one" : "other"
            case .filipino: return n <= 3 || ![4, 6, 9].contains(n10) ? "one" : "other"
            case .oneTwo, .hebrew: return n == 1 ? "one" : n == 2 ? "two" : "other"
            case .eastSlavic:
                if n10 == 1 && n100 != 11 { return "one" }
                if (2...4).contains(n10) && !(12...14).contains(n100) { return "few" }
                return "many"
            case .polish:
                if n == 1 { return "one" }
                if (2...4).contains(n10) && !(12...14).contains(n100) { return "few" }
                return "many"
            case .czech: return n == 1 ? "one" : (2...4).contains(n) ? "few" : "other"
            case .southSlavic:
                if n10 == 1 && n100 != 11 { return "one" }
                if (2...4).contains(n10) && !(12...14).contains(n100) { return "few" }
                return "other"
            case .slovenian:
                switch n100 {
                case 1: return "one"
                case 2: return "two"
                case 3, 4: return "few"
                default: return "other"
                }
            case .lithuanian:
                if (11...19).contains(n100) { return "other" }
                if n10 == 1 { return "one" }
                return n10 >= 2 ? "few" : "other"
            case .latvian:
                if n10 == 0 || (11...19).contains(n100) { return "zero" }
                return n10 == 1 && n100 != 11 ? "one" : "other"
            case .romanian:
                if n == 1 { return "one" }
                return n == 0 || (1...19).contains(n100) ? "few" : "other"
            case .arabic:
                switch n {
                case 0: return "zero"
                case 1: return "one"
                case 2: return "two"
                default: return (3...10).contains(n100) ? "few" : (11...99).contains(n100) ? "many" : "other"
                }
            case .irish:
                switch n {
                case 1: return "one"
                case 2: return "two"
                case 3...6: return "few"
                case 7...10: return "many"
                default: return "other"
                }
            case .welsh:
                switch n {
                case 0: return "zero"
                case 1: return "one"
                case 2: return "two"
                case 3: return "few"
                case 6: return "many"
                default: return "other"
                }
            case .maltese:
                if n == 1 { return "one" }
                if n == 2 { return "two" }
                if n == 0 || (3...10).contains(n100) { return "few" }
                return (11...19).contains(n100) ? "many" : "other"
            }
        }
    }

    /// Every language v57 translates into (v57/Localizations), by CLDR's rules; a language not listed has none.
    static let rules: [String: Rule] = {
        var rules: [String: Rule] = [:]
        let groups: [(Rule, String)] = [
            (.one, "af an ast az bg brx ca ce chr ckb da de dv el en eo et eu fi fo fur fy gl gsw ha haw hu ia io ka kk"
                + " kl ks ku ky lb lij ml mn mr nb ne nl nn no or ps rm sc sd so sq sv sw ta te tk tr ug ur uz yi"),
            (.zeroOne, "ak am as bho bn doi fa ff gu hi hy kab kn kok ln mg nso pa pcm si ti wa zu"),
            (.zeroOneMillions, "fr pt"),
            (.oneMillions, "es it pt_pt ca vec"),
            (.endsInOne, "is mk"),
            (.filipino, "fil tl"),
            (.oneTwo, "iu naq sat se sma smi smj smn sms"),
            (.eastSlavic, "ru uk be"),
            (.polish, "pl"),
            (.czech, "cs sk"),
            (.southSlavic, "hr sr bs sh"),
            (.slovenian, "sl"),
            (.lithuanian, "lt"),
            (.latvian, "lv prg"),
            (.romanian, "ro mo"),
            (.arabic, "ar ars"),
            (.irish, "ga"),
            (.welsh, "cy"),
            (.maltese, "mt"),
            (.hebrew, "he iw"),
        ]
        for (rule, codes) in groups {
            for code in codes.split(separator: " ") { rules[String(code)] = rule }
        }
        return rules
    }()
}

/// A `.stringsdict` entry: its format with `%#@name@` variables, and each variable's forms by plural category.
package struct PluralFormat: Equatable {
    var format: String
    var variables: [String: [String: String]]
    /// The language whose rules pick the forms (the `.lproj` the entry came from).
    let language: String

    init?(entry: [String: Any], language: String) {
        guard let format = entry["NSStringLocalizedFormatKey"] as? String else { return nil }
        var variables: [String: [String: String]] = [:]
        for (name, value) in entry {
            guard let spec = value as? [String: Any], spec["NSStringFormatSpecTypeKey"] as? String == "NSStringPluralRuleType"
            else { continue }
            variables[name] = spec.compactMapValues { $0 as? String }
        }
        self.format = format
        self.variables = variables
        self.language = language
    }

    /// A plural form may omit an argument, leaving a position like `%2$@` with no `%1$`.
    /// swift-corelibs-foundation can read the wrong C argument across that gap.
    package static func fill(_ format: String, locale: Locale?, arguments: [CVarArg]) -> String {
        if format.contains("$") {
            let parts = Spec.parse(format)
            var filled = ""
            var values: [CVarArg] = []
            for part in parts {
                switch part {
                case .literal(let text):
                    filled += text
                case .spec(let index, let conversion, _) where arguments.indices.contains(index) && !conversion.contains("*"):
                    filled += "%\(conversion)"
                    values.append(arguments[index])
                default:
                    return String(format: format, locale: locale, arguments: arguments)
                }
            }
            return String(format: filled, locale: locale, arguments: values)
        }
        return String(format: format, locale: locale, arguments: arguments)
    }

    package init(format: String, variables: [String: [String: String]], language: String) {
        self.format = format
        self.variables = variables
        self.language = language
    }

    /// The format with each variable replaced by its form for the count in its argument (`count(index)`, nil: "other").
    /// Forms that use their number once keep the arguments in order; otherwise every specifier is numbered (`%2$@`),
    /// so a form without its number ("a server") doesn't shift the arguments after it.
    package func resolved(locale: Locale? = nil, count: (Int) -> PluralNumber?) -> String {
        let outer = Spec.parse(format)
        var pieces: [(String, Int?, String)] = []  // (literal, argument, conversion)
        var keepsOrder = true
        for piece in outer {
            switch piece {
            case .literal(let text): pieces.append((text, nil, ""))
            case .spec(let index, let conversion, let positional):
                if positional { keepsOrder = false }
                pieces.append(("", index, conversion))
            case .variable(let index, let name, let positional):
                if positional { keepsOrder = false }
                let form = self.form(name, count: count(index), language: locale?.identifier ?? language)
                let inner = Spec.parse(form)
                if inner.filter(\.isSpec).count != 1 { keepsOrder = false }
                // A form's first specifier is its variable's argument; the ones after it read the arguments that follow,
                // as in Apple's Foundation ("%lld more refs: %@" is the count, then the names), unless numbered.
                var following = 0
                for part in inner {
                    switch part {
                    case .literal(let text): pieces.append((text, nil, ""))
                    case .spec(let own, let conversion, let positional):
                        if positional { keepsOrder = false }
                        pieces.append(("", positional ? own : index + following, conversion))
                        if !positional { following += 1 }
                    // A variable inside a form isn't supported: its number stands there.
                    case .variable:
                        pieces.append(("", index + following, "lld"))
                        following += 1
                    }
                }
            }
        }
        var result = ""
        for (literal, index, conversion) in pieces {
            guard let index else { result += literal; continue }
            result += keepsOrder ? "%\(conversion)" : "%\(index + 1)$\(conversion)"
        }
        return result
    }

    private func form(_ name: String, count: PluralNumber?, language: String) -> String {
        guard let forms = variables[name] else { return "" }
        guard let count else { return forms["other"] ?? "" }
        // As Apple's Foundation: a "zero" form is used for 0 in every language.
        if count.wholeMagnitude == 0, let zero = forms["zero"] { return zero }
        return forms[PluralRules.category(count, language: language)] ?? forms["other"] ?? ""
    }

    /// A printf format split into text and specifiers, each with the argument it reads.
    enum Spec {
        case literal(String)
        /// A specifier (its conversion without `%` and position, e.g. "lld", "@", ".2f").
        case spec(index: Int, conversion: String, positional: Bool)
        /// `%#@name@`.
        case variable(index: Int, name: String, positional: Bool)

        var isSpec: Bool {
            if case .literal = self { return false }
            return true
        }

        static func parse(_ format: String) -> [Spec] {
            var result: [Spec] = []
            var literal = ""
            var next = 0
            let scalars = Array(format.unicodeScalars)
            var i = 0
            func flush() {
                if !literal.isEmpty { result.append(.literal(literal)); literal = "" }
            }
            while i < scalars.count {
                let scalar = scalars[i]
                guard scalar == "%", i + 1 < scalars.count else {
                    literal.unicodeScalars.append(scalar)
                    i += 1
                    continue
                }
                if scalars[i + 1] == "%" {
                    literal += "%%"
                    i += 2
                    continue
                }
                var j = i + 1
                // `N$`: an explicit argument.
                var position: Int?
                var digits = ""
                var k = j
                while k < scalars.count, ("0"..."9").contains(scalars[k]) { digits.unicodeScalars.append(scalars[k]); k += 1 }
                if !digits.isEmpty, k < scalars.count, scalars[k] == "$", let value = Int(digits), value > 0 {
                    position = value - 1
                    j = k + 1
                }
                let index = position ?? next
                if position == nil { next += 1 }
                if j + 1 < scalars.count, scalars[j] == "#", scalars[j + 1] == "@" {
                    var name = ""
                    var m = j + 2
                    while m < scalars.count, scalars[m] != "@" { name.unicodeScalars.append(scalars[m]); m += 1 }
                    flush()
                    result.append(.variable(index: index, name: name, positional: position != nil))
                    i = min(m + 1, scalars.count)
                    continue
                }
                // Flags, width, precision and length up to the conversion character.
                var conversion = ""
                var m = j
                while m < scalars.count {
                    let c = scalars[m]
                    conversion.unicodeScalars.append(c)
                    m += 1
                    if "@dDiuUxXoOfFeEgGaAcCsSp".unicodeScalars.contains(c) { break }
                }
                flush()
                result.append(.spec(index: index, conversion: conversion, positional: position != nil))
                i = m
            }
            flush()
            return result
        }
    }
}

/// The `.stringsdict` tables in bundles, read once each.
enum PluralTables {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var tables: [String: [String: Any]?] = [:]

    static func entry(_ url: URL, key: String, language: String) -> PluralFormat? {
        guard let entry = load(url)?[key] as? [String: Any] else { return nil }
        return PluralFormat(entry: entry, language: language)
    }

    private static func load(_ url: URL) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = tables[url.path] { return cached }
        var table: [String: Any]?
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            table = plist as? [String: Any]
        }
        tables[url.path] = .some(table)
        return table
    }

    /// Forgets the tables read (tests; a language pack replaced on disk keeps its new folder's paths).
    static func forget() {
        lock.lock()
        tables.removeAll()
        lock.unlock()
    }
}
