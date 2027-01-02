import Foundation
import Testing
@testable import FieldNotesCore
@testable import FieldNotesUI

/// The catalog is written by hand, so this test does what Xcode's extraction does: each word of the app must be in it.
@Suite struct CatalogTests {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            let localizations: [String: Localization]
        }

        struct Localization: Decodable {
            struct Unit: Decodable { let state: String, value: String }
            struct Variant: Decodable { let stringUnit: Unit }
            struct Variations: Decodable { let plural: [String: Variant] }
            let stringUnit: Unit?
            let variations: Variations?

            var values: [String] { (stringUnit.map { [$0.value] } ?? []) + (variations?.plural.values.map(\.stringUnit.value) ?? []) }
        }

        let strings: [String: Entry]
    }

    private let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../Sources/FieldNotesUI").standardizedFileURL

    private func catalog() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: sources.appendingPathComponent("Resources/Localizable.xcstrings")))
    }

    /// The keys in the code, with `%` for each interpolation.
    private func usedKeys() throws -> Set<String> {
        let call = #/localized\("((?:[^"\\]|\\\((?:[^()]|\([^()]*\))*\))*)"\)/#
        let interpolation = #/\\\((?:[^()]|\([^()]*\))*\)/#
        var keys: Set<String> = [], calls = 0
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            calls += text.components(separatedBy: "localized(\"").count - 1
            for match in text.matches(of: call) { keys.insert(String(match.output.1).replacing(interpolation, with: "%")) }
            // Every call has one literal and nothing else, or this test could miss a word.
            #expect(text.matches(of: call).count == text.components(separatedBy: "localized(\"").count - 1, "\(file.lastPathComponent)")
        }
        #expect(calls > 150)
        return keys
    }

    private func specifiers(_ text: String) -> [String] { text.matches(of: #/%(@|lld)/#).map { String($0.output.0) } }

    @Test func theCatalogHasEveryWordAndNoOthers() throws {
        let keys = Set(try catalog().strings.keys.map { $0.replacing(#/%(@|lld)/#, with: "%") })
        let used = try usedKeys()
        #expect(used.subtracting(keys).sorted() == [])
        #expect(keys.subtracting(used).sorted() == [])
    }

    @Test func everyWordIsTranslatedWithTheSameArguments() throws {
        for (key, entry) in try catalog().strings {
            let chinese = entry.localizations["zh-Hans"]?.values ?? []
            #expect(!chinese.isEmpty && !chinese.contains(""), "\(key)")
            for value in entry.localizations.values.flatMap(\.values) { #expect(specifiers(value) == specifiers(key), "\(key)") }
        }
    }

    @Test func allCasesHaveDifferentNames() {
        #expect(Set(Activity.allCases.map(\.name)).count == Activity.allCases.count)
        #expect(Set(Weather.allCases.map(\.name)).count == Weather.allCases.count)
        #expect(Set(TagColor.allCases.map(\.name)).count == TagColor.allCases.count)
        #expect(Set(JournalFilter.Order.allCases.map(\.name)).count == JournalFilter.Order.allCases.count)
    }

    @Test func durationsLeaveOutTheEmptyPart() {
        #expect(durationText(5400) == localized("\(1) h \(30) min"))
        #expect(durationText(7200) == localized("\(2) h"))
        #expect(durationText(60) == localized("\(1) min"))
    }
}
