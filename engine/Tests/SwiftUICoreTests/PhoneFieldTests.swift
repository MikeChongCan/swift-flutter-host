import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PhoneFieldTests {
    private func fields(_ host: TestHost) -> [ResolvedTextField] {
        host.allViews.compactMap {
            guard case .textField(let field) = $0.content else { return nil }
            return field
        }
    }

    @Test func titleIsThePromptAndEditingKeepsTheBinding() throws {
        let model = FormModel()
        let host = TestHost(Form {
            TextField("Name", text: Binding(get: { model.name }, set: { model.name = $0 }))
            TextField("Notes", text: .constant(""), axis: .vertical).lineLimit(2...5)
            SecureField("Password", text: .constant(""))
            TextEditor(text: .constant(""), prompt: Text("Details"))
            TextField(text: .constant("")) { Text("City") }
        }, interfaceFamily: .phone)
        let inputs = fields(host)
        #expect(inputs.map(\.placeholder) == ["Name", "Notes", "Password", "Details", "City"])
        #expect(!host.texts.contains("Name"))
        #expect(inputs.allSatisfy { $0.alignment == .leading })
        try #require(inputs.count == 5)
        #expect(inputs[0].style == .plain)
        #expect(inputs[1].wraps)
        #expect(inputs[2].isSecure)
        #expect(inputs[3].isMultiline)
        host.type("Ada")
        #expect(model.name == "Ada")
        #expect(fields(host).first?.text == "Ada")
        host.type("")
        #expect(fields(host).first?.placeholder == "Name")
    }

    @Test func promptDoesNotReplaceSpokenTitle() throws {
        let host = TestHost(Form {
            TextField("Address", text: .constant(""), prompt: Text("Street and number"))
                .disabled(true)
                .dynamicTypeSize(.accessibility1)
            TextField("Other", text: .constant(""))
        }.environment(\.colorScheme, .dark).environment(\.layoutDirection, .rightToLeft), interfaceFamily: .phone)
        let inputs = fields(host)
        try #require(inputs.count == 2)
        #expect(inputs[0].placeholder == "Street and number")
        #expect(!inputs[0].isEnabled)
        #expect(inputs[0].font.size > inputs[1].font.size)
        #expect(host.allViews.contains { $0.accessibility?.label == "Address" })
    }

    @Test func roundedFieldsKeepTheirTitleAndGrowBeyondTheMinimum() {
        let host = TestHost(VStack(spacing: 0) {
            TextField("Title", text: .constant(""), prompt: Text("Hint"))
            SecureField("Key", text: .constant("abc")).disabled(true)
            TextField("Large", text: .constant("Hello")).dynamicTypeSize(.accessibility5)
            SecureField("Large key", text: .constant("")).dynamicTypeSize(.accessibility5)
        }.textFieldStyle(.roundedBorder), interfaceFamily: .phone)
        let editors = host.allViews.filter { if case .textField = $0.content { return true }; return false }
        let heights = editors.map(\.frame.height)
        #expect(heights.prefix(2) == [34, 34])
        #expect(heights.suffix(2).allSatisfy { $0 > 34 })
        #expect(editors.compactMap { $0.accessibility?.label } == ["Title", "Key", "Large", "Large key"])
        #expect(fields(host).allSatisfy { $0.style == .roundedBorder })
    }

    @Test func desktopKeepsItsSeparateLabel() throws {
        let host = TestHost(Form { TextField("Name", text: .constant("")) })
        let field = try #require(fields(host).first)
        #expect(host.texts.contains("Name"))
        #expect(field.placeholder.isEmpty)
        #expect(field.alignment == .trailing)
    }
}
