import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Observable
private final class PickerChoice {
    var value = 1
}

@MainActor
struct PickerBindingTests {
    /// A parent passes down an immutable snapshot plus a write callback.
    private struct Options: View {
        let model: PickerChoice

        var body: some View {
            let current = model.value
            let binding = Binding(get: { current }, set: { model.value = $0 })
            Picker("Count", selection: binding) {
                Text("One").tag(1)
                Text("Two").tag(2)
                Text("Three").tag(3)
            }
            .pickerStyle(.menu)
        }
    }

    @Test func replacingSourcesRetargetsMountedOptions() {
        struct Choices: View {
            let a, b, c: PickerChoice
            @State var switched = false
            var body: some View {
                let values = (switched ? [b, c] : [a, b]).map { choice in
                    Binding(get: { choice.value }, set: { choice.value = $0 })
                }
                VStack {
                    Button("Switch") { switched.toggle() }
                    Picker("Count", sources: values, selection: \.self) {
                        Text("One").tag(1)
                        Text("Two").tag(2)
                    }.pickerStyle(.segmented)
                }
            }
        }
        let a = PickerChoice(), b = PickerChoice(), c = PickerChoice()
        let host = TestHost(Choices(a: a, b: b, c: c), interfaceFamily: .phone)
        func hasSelection() -> Bool {
            host.allViews.contains { $0.accessibility?.traits.contains(.isSelected) == true }
        }
        #expect(hasSelection())
        host.tap("Switch")
        c.value = 2
        host.flush()
        #expect(!hasSelection())
        c.value = 1
        host.flush()
        host.tap("Two")
        #expect([a.value, b.value, c.value] == [1, 2, 2])
        #expect(hasSelection())
    }

    @Test func closedLabelUpdatesAfterSelectingFromMenu() throws {
        let model = PickerChoice()
        let host = TestHost(Options(model: model), interfaceFamily: .phone)
        host.tap("One")
        host.finishAnimations()
        try #require(host.texts.contains("Two"))
        host.tap("Two")
        host.finishAnimations()
        #expect(model.value == 2)
        try #require(host.texts.contains("Two"))
        #expect(!host.texts.contains("One"))
        #expect(!host.texts.contains("Three"))
        host.tap("Two")
        host.finishAnimations()
        try #require(host.texts.contains("One"))
        host.tap("One")
        host.finishAnimations()
        #expect(model.value == 1)
        #expect(host.texts.contains("One"))
        #expect(!host.texts.contains("Two"))
    }

    @Test func externalReplacementRefreshesTheSelectedTag() {
        let model = PickerChoice()
        let host = TestHost(Options(model: model))
        #expect(host.texts.contains("One"))
        model.value = 3
        host.flush()
        #expect(host.texts.contains("Three"))
        #expect(!host.texts.contains("One"))
    }
}
