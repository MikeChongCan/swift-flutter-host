import Foundation
import Testing
import Observation
@testable import FlutterBackend
@testable import _SwiftUICore

@MainActor @Observable private final class EditorModel {
    var value = AttributedString("")
}

extension SessionTests {
    @Test func editableRunsUseSelectionOffsetsWithoutReplacingComposingText() throws {
        var value = AttributedString("😀abc字")
        let range = try #require(value.range(of: "abc"))
        value[range][TextAttributes.ForegroundColorAttribute.self] = .red
        value[range][TextAttributes.BackgroundColorAttribute.self] = .yellow
        value[range].inlinePresentationIntent = [.stronglyEmphasized, .emphasized]
        let model = EditorModel()
        model.value = value
        let host = session(TextEditor(text: Binding(get: { model.value }, set: { model.value = $0 })))
        defer { host.tearDown() }
        let initial = frame(host, 100)
        let id = try #require(initial.fields.first)
        let runs = try #require(initial.editorRuns[id])
        #expect(runs.map(\.0) == [2..<5, 2..<5])
        #expect(runs.map(\.1) == [1, 2 | 4 | 8])
        #expect(initial.reports.isEmpty)
        host.handle(.focusGained, node: id, a: 0)
        host.edit(.init(text: "😀abcに", selection: 6..<6, isComposing: true), node: id, sequence: 1)
        let next = frame(host, 100.1)
        #expect(String(model.value.characters) == "😀abcに")
        #expect(next.fieldCarriesText[id] == false)
        #expect(next.editorRuns[id]?.first?.0 == 2..<5)
        host.edit(.init(text: "😀abc日", selection: 6..<6), node: id, sequence: 2)
        #expect(String(model.value.characters) == "😀abc日")
        let kept = try #require(model.value.range(of: "abc"))
        #expect(model.value[kept].inlinePresentationIntent == [.stronglyEmphasized, .emphasized])
    }

    @Test func attributedEditorKeepsTheExactScalarsTheKeyboardCommitted() {
        let old = AttributedString("café")
        let typed = "cafe\u{301}"
        let value = TextEditor.replacingCharacters(of: old, with: typed)
        #expect(String(value.characters).utf8.elementsEqual(typed.utf8))
    }

    @Test func styledEditorUsesPhoneDynamicTypeBeforeSecondaryScaling() throws {
        let host = session(TextEditor(text: .constant("A note"))
            .lineSpacing(3)
            .font(.title2)
            .dynamicTypeSize(.accessibility2)
            .textScale(.secondary))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        let id = try #require(batch.fields.first)
        #expect(batch.fieldTypography[id]?.nominal == 39)
        #expect(batch.editorRuns[id]?.isEmpty == true)
        #expect(batch.reports.isEmpty)
    }

    @Test func highlightingAndTextInputTraits() throws {
        let host = session(TextEditor(text: .constant("let word")).textEditorHighlighting("theme") { _ in
            [.init(range: 0..<3, color: .red, isBold: true, isMonospaced: true, scale: 1.25)]
        }.lineSpacing(4))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        let id = try #require(batch.fields.first)
        let runs = try #require(batch.editorRuns[id])
        #expect(runs.map(\.1) == [1, 4 | 32 | 512])
        #expect(batch.reports.isEmpty)
        var field = ResolvedTextField(text: "", placeholder: "", isEnabled: true, font: Font.body.resolve())
        for type in ["name", "familyName", "postalCode", "fullStreetAddress", "creditCardNumber", "organizationName"] {
            field.contentType = type
            #expect(field.autofillHint == type)
            #expect(field.unsupportedParts.isEmpty)
        }
    }
}
