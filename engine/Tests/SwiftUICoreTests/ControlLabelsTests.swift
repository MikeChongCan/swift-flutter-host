import Foundation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor
struct ControlLabelsTests {
    @MainActor final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
        var binding: Binding<Value> { Binding(get: { self.value }, set: { self.value = $0 }) }
    }

    @Test func pickerUsesCommonSelectionAndWritesEverySource() {
        let a = Box(1), b = Box(2)
        let picker = Picker("Choice", systemImage: "star", sources: [a.binding, b.binding], selection: \.self) {
            Text("One").tag(1)
            Text("Two").tag(2)
        }
        #expect(picker.commonSelection == nil)
        #expect(!picker.selectionContext.isSelected(1))
        #expect(TestHost(picker).texts.contains("—"))
        picker.selectionContext.select(2)
        #expect(a.value == 2 && b.value == 2)
        #expect(picker.commonSelection == AnyHashable(2) && picker.selectionContext.isSelected(2))
        #expect(TestHost(picker).texts.contains("Two"))
        picker.selectionContext.select("wrong type")
        #expect(a.value == 2 && b.value == 2)
        let empty = Picker("Empty", sources: [Binding<Int>](), selection: \.self) { Text("One").tag(1) }
        #expect(!empty.selectionContext.isSelected(1) && empty.commonSelection == nil)
    }

    @Test func pickerValueLabelsReplaceOnlyTheDisplayedSelection() {
        let a = Box(1), b = Box(2)
        let custom = Picker("Choice", image: "badge", sources: [a.binding, b.binding], selection: \.self) {
            Text("One").tag(1)
        } currentValueLabel: { Text("Custom") }
        #expect(TestHost(custom).texts.contains("Custom"))
        #expect(custom.label.icon.source == .named("badge"))
        custom.selectionContext.select(1)
        #expect(b.value == 1)
        let named = Picker("Text", selection: a.binding) { Text("One").tag(1) } currentValueLabel: { Text("Other") }
        #expect(TestHost(named).texts.contains("Other"))
        let single = Picker("Symbol", systemImage: "star", selection: a.binding) { Text("One").tag(1) }
        #expect(single.label.icon.source == .system("star"))
        #expect(TestHost(single).texts.contains("One"))
    }

    @Test func namedControlsPreserveActionsAndBindingSemantics() {
        var calls = 0
        let button = Button("Open", image: "folder", role: .destructive) { calls += 1 }
        #expect(button.role == .destructive && button.label.icon.source == .named("folder"))
        TestHost(button).tap("Open")
        let menu = Menu("Menu", image: "folder") { Text("Option") } primaryAction: { calls += 1 }
        menu.primaryAction?()
        #expect(calls == 2)
        #expect(Menu("Menu", image: "folder") { Text("Choice") }.label.title.plainString == "Menu")
        let a = Box(true), b = Box(false)
        let toggle = Toggle("Both", image: "badge", sources: [a.binding, b.binding], isOn: \.self)
        #expect(toggle.isMixed?() == true)
        toggle.isOn.wrappedValue = true
        #expect(a.value && b.value)
        let symbols = Toggle("Both", systemImage: "star", sources: [a.binding, b.binding], isOn: \.self)
        symbols.isOn.wrappedValue = false
        #expect(!a.value && !b.value)
        #expect(Toggle("A", image: "badge", isOn: a.binding).label.icon.source == .named("badge"))
        #expect(TestHost(ContentUnavailableView("Empty", image: "folder", description: Text("Details"))).texts.contains("Details"))
        let link = ShareLink("Send", items: ["a", "b"], subject: Text("Subject"), message: Text("Message"))
        #expect(link.items as? [String] == ["a", "b"])
        #expect(link.subject == "Subject" && link.message == "Message")
        _ = UnsupportedNotes.shared.take()
        let preview = ShareLink("Send", items: ["a"]) { SharePreview($0) }
        #expect(preview.items.count == 1 && UnsupportedNotes.shared.take().contains("ShareLink preview"))
    }

    @Test func stepperReportsEditingAroundEnabledActions() throws {
        let box = Box(2)
        var changes: [Bool] = []
        let host = TestHost(Stepper("Amount", value: box.binding, in: 0...3, step: 2, onEditingChanged: { changes.append($0) }))
        let buttons = host.allViews.compactMap { $0.node?.actions.primary }
        let increase = try #require(buttons.first)
        increase()
        #expect(box.value == 3 && changes == [true, false])
        increase()
        #expect(changes.count == 2)
        let decrease = try #require(buttons.last)
        decrease()
        #expect(box.value == 1 && changes == [true, false, true, false])
        let formatted = Stepper("Amount", value: box.binding, step: 3, format: .number, onEditingChanged: { changes.append($0) })
        #expect(formatted.valueField != nil)
        formatted.onIncrement?()
        #expect(box.value == 4)
    }

    @Test func textFieldRoundTripsUnicodeSelectionAndFormatter() throws {
        let word = "a😀b", selection = Box<TextSelection?>(nil)
        let host = TestHost(TextField("Word", text: .constant(word), selection: selection.binding, prompt: Text("Type"), axis: .vertical))
        let actions = try #require(host.allViews.first { $0.node?.actions.setSelection != nil }?.node?.actions)
        actions.setSelection?(1..<3)
        #expect(selection.value == TextSelection(range: word.index(after: word.startIndex)..<word.index(before: word.endIndex)))
        #expect(actions.currentText?()?.selection == 1..<3)
        let field = TextField(text: .constant(word), selection: selection.binding) { Text("Word") }
        #expect(field.selection?.wrappedValue == selection.value)
        let number = Box(1)
        let formatter = NumberFormatter()
        let formatted = TextField(value: number.binding, formatter: formatter) { Text("Amount") }
        formatted.text.wrappedValue = "42"
        #expect(number.value == 42)
        #expect(TextField("Number", value: number.binding, formatter: formatter).text.wrappedValue == "42")
    }
}

extension ControlLabelsTests {
    @Test func primitiveStyleCanRebuildItsButtonWithoutRecursing() {
        struct Wrapped: PrimitiveButtonStyle {
            func makeBody(configuration: Configuration) -> some View {
                Button(configuration).accessibilityIdentifier(configuration.role == .confirm ? "confirm" : "other")
            }
        }
        var calls = 0
        let button = Button(role: .confirm) { calls += 1 }
        let host = TestHost(button.buttonStyle(Wrapped()))
        #expect(host.allViews.contains { $0.accessibility?.identifier == "confirm" })
        host.tap("Confirm")
        #expect(calls == 1)
        #expect(button.label.systemImage == "checkmark")
        #expect(Button(role: .cancel) {}.label.systemImage == "xmark")
        #expect(Button(role: .close) {}.label.title == "Close")
        #expect(Button(role: .destructive) {}.label.systemImage == "trash")
    }
}
