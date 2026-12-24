import Foundation
import Testing
import SwiftUIHeadless

@MainActor private final class Model: ObservableObject {
    @Published var text = ""
    @Published var isOn = false
    @Published var level = 0.0
}

private struct Fields: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack {
            TextField("text", text: $model.text)
            Toggle("on", isOn: $model.isOn)
            Slider(value: $model.level)
        }
    }
}

/// A control that is only handed `$model.property` shows what the app writes to the property.
@Suite @MainActor struct ObservableObjectBindingTests {
    @Test func controlsShowTheAppsWrites() {
        let model = Model(), host = TestHost(Fields(model: model))
        model.text = "written"; model.isOn = true; model.level = 0.5
        host.flush()
        #expect(host.allViews.contains { if case .textField(let field) = $0.content { field.text == "written" } else { false } })
        #expect(host.allViews.contains { if case .toggle(let toggle) = $0.content { toggle.isOn } else { false } })
        #expect(host.allViews.contains { if case .slider(let slider) = $0.content { slider.value == 0.5 } else { false } })
    }

    @Test func currentTextIsReadBeforeTheUpdate() throws {
        struct Send: View {
            @State var text = "hello"
            var body: some View { VStack { TextField("text", text: $text); Button("send") { text = "" } } }
        }
        let host = TestHost(Send())
        let field = try #require(host.allViews.first { if case .textField = $0.content { true } else { false } })
        #expect(field.node?.actions.currentText?() == TextFieldValue(text: "hello"))
        var view: HeadlessView? = host.view(withText: "send")
        while let current = view, current.node?.actions.primary == nil { view = current.superview }
        view?.node?.actions.primary?()
        #expect(field.node?.actions.currentText?() == TextFieldValue(text: ""))
        if case .textField(let shown) = field.content { #expect(shown.text == "hello", "the graph has not updated yet") }
    }
}
