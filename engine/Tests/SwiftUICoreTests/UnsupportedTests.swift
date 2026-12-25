import Testing
import _SwiftUICore
import SwiftUIHeadless

/// What the engine takes but does not carry out is reported, and changes nothing else.
@MainActor struct UnsupportedTests {
    private struct Screen: View {
        @State var isHidden = false
        var body: some View {
            VStack {
                Button("Hide") { isHidden = true }
                Text("a").navigationBarBackButtonHidden(isHidden)
            }
        }
    }

    @Test func aModifierWithoutEffectIsReported() {
        let host = TestHost(Text("a").blur(radius: 3).geometryGroup())
        #expect(host.backend.unsupported.sorted() == ["blur", "geometryGroup"])
    }

    @Test func aValueThatAsksForNothingIsNotReported() {
        let host = TestHost(Text("a").blur(radius: 0).navigationBarBackButtonHidden(false).navigationBarTitleDisplayMode(.automatic)
            .presentationDetents([.large]).presentationDragIndicator(.hidden).scrollTargetLayout(isEnabled: false).submitLabel(.return))
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func aValueThatChangesIsReportedThen() {
        let host = TestHost(Screen())
        #expect(host.backend.unsupported.isEmpty)
        host.tap("Hide")
        host.flush()
        #expect(host.backend.unsupported == ["navigationBarBackButtonHidden"])
    }

    /// The modifier is on a group: its views stay views of the stack, and there is one report for all.
    @Test func aGroupStaysAGroup() {
        let plain = TestHost(VStack(spacing: 5) { Group { Text("a"); Text("b"); Text("c") } })
        let modified = TestHost(VStack(spacing: 5) { Group { Text("a"); Text("b"); Text("c") }.ignoresSafeArea() })
        #expect(plain.view(withText: "c")?.absoluteFrame == modified.view(withText: "c")?.absoluteFrame)
        #expect(modified.backend.unsupported == ["ignoresSafeArea"])
    }

    @Test func whatIsNoViewIsNoted() {
        _ = UnsupportedNotes.shared.take()
        _ = Text("a").textScale(.default)
        _ = Text("a").textScale(.secondary)
        #expect(UnsupportedNotes.shared.take().contains("textScale"))
    }
}
