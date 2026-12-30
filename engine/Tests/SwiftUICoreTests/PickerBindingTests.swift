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
