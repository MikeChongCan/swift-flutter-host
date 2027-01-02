import FieldNotesCore
import Foundation
import Testing
@testable import FieldNotesUI

@MainActor @Suite struct ExportTests {
    @Test func shareAndPreviewWaitForTheSelectedFormatAndIgnoreLateResults() async throws {
        let store = try await FieldNotesStore.open(at: nil, reminders: InMemoryReminders(), isDemo: true)
        let locale = Locale(identifier: "en_US")
        let markdown = ExportView.Request(format: .markdown, revision: 1, locale: locale)
        let json = ExportView.Request(format: .json, revision: 1, locale: locale)
        var output = ExportView.Output()
        let first = try #require(await store.export(.markdown, labels: ExportLabels(), locale: locale))
        output.finish(first, for: markdown, current: markdown)
        #expect(output.payload(for: markdown) == first)
        #expect(output.payload(for: json) == nil)
        let second = try #require(await store.export(.json, labels: ExportLabels(), locale: locale))
        output.finish(second, for: json, current: json)
        output.finish(first, for: markdown, current: json)
        #expect(output.payload(for: json) == second)
        #expect(output.payload(for: markdown) == nil)
        #expect(output.payload(for: .init(format: .json, revision: 2, locale: locale)) == nil)
    }
}
