import Observation
import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
struct ForwardedToggleTests {
    private struct Forward: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View {
            Toggle(configuration)
        }
    }

    private struct HiddenLabel: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View {
            Toggle(configuration).toggleStyle(.switch).labelsHidden()
        }
    }

    @MainActor @Observable final class Selection {
        var selected = false
        var binding: Binding<Bool> {
            Binding(get: { self.selected }, set: { self.selected = $0 })
        }
    }

    @Test func forwardingPreservesTheLabelAndWritesThroughToTheSource() {
        let selection = Selection()
        let host = TestHost(Toggle("Lamp", isOn: selection.binding).toggleStyle(Forward()), interfaceFamily: .phone)
        #expect(host.texts.filter { $0 == "Lamp" }.count == 1)
        host.tap("Lamp")
        #expect(selection.selected)
        selection.selected = false
        host.flush()
        #expect(host.allViews.compactMap(\.accessibility).first { $0.label == "Lamp" }?.isOn == false)
    }

    @Test func forwardedSwitchKeepsItsMixedStateAndAccessibleNameWithLabelsHidden() throws {
        let a = Selection(), b = Selection()
        a.selected = true
        let host = TestHost(Toggle(sources: [a, b], isOn: \.binding) { Text("Lighting") }
            .toggleStyle(HiddenLabel()), interfaceFamily: .phone)
        #expect(!host.texts.contains("Lighting"))
        let control = try #require(host.allViews.compactMap(\.accessibility).first { $0.label == "Lighting" })
        #expect(control.value == "Mixed")
        control.actions.first?.perform()
        host.flush()
        #expect(a.selected && b.selected)
        let updated = try #require(host.allViews.compactMap(\.accessibility).first { $0.label == "Lighting" })
        #expect(updated.isOn == true && updated.value != "Mixed")
    }
}
