import Foundation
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
        #expect(host.backend.unsupported.sorted() == ["blur"])
    }

    @Test func aValueThatAsksForNothingIsNotReported() {
        let host = TestHost(Text("a").blur(radius: 0).navigationBarBackButtonHidden(false).navigationBarTitleDisplayMode(.automatic)
            .presentationDetents([.large]).presentationDragIndicator(.hidden).scrollTargetLayout(isEnabled: false).submitLabel(.return))
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func enabledTextSelectionIsReported() {
        let enabled = TestHost(Text("a").textSelection(.enabled))
        let disabled = TestHost(Text("a").textSelection(.disabled))
        #expect(enabled.backend.unsupported == ["textSelection"])
        #expect(disabled.backend.unsupported.isEmpty)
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

    @Test func theValuesOfAnImageAndALineThatAreNotDrawnAreNoted() {
        _ = UnsupportedNotes.shared.take()
        let shape = RoundedRectangle(cornerRadius: 3)
        _ = Image("a").resizable()
        _ = Image("a").resizable(capInsets: EdgeInsets(), resizingMode: .stretch)
        _ = (shape.stroke(.red), shape.stroke(.red, lineWidth: 2, antialiased: true), shape.strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        #expect(!UnsupportedNotes.shared.take().contains { $0.hasPrefix("stroke") || $0.hasPrefix("resizable") })
        let caps = EdgeInsets(top: 1, leading: 2, bottom: 3, trailing: 4)
        let host = TestHost(VStack {
            Image("a").resizable(capInsets: caps)
            Image("b").resizable(resizingMode: .tile)
            Image("c").resizable(capInsets: caps, resizingMode: .tile).resizable()
        })
        #expect(host.backend.unsupported == ["resizable capInsets or tile", "resizable capInsets or tile"])
        let images = host.allViews.compactMap { if case .image(let image) = $0.content { image } else { nil } }
        #expect(images.map(\.capInsets) == [caps, EdgeInsets(), EdgeInsets()])
        #expect(images.map(\.resizingMode) == [.stretch, .tile, .stretch])
        let lines = TestHost(VStack {
            shape.stroke(.red, lineWidth: 1, antialiased: false)
            shape.strokeBorder(.red, style: StrokeStyle(), antialiased: false)
        })
        #expect(Set(lines.backend.unsupported).isSuperset(of: ["stroke antialiased: false", "strokeBorder antialiased: false"]))
    }

    @Test func groupedCardsAreReported() {
        let host = TestHost(List { Text("a") }.listStyle(.insetGrouped))
        #expect(host.backend.unsupported.contains("listStyle insetGrouped") && host.texts.contains("a"))
    }

    @Test func textScaleReportsOnlyUnavailableLineMetricsAtRenderingTime() {
        _ = UnsupportedNotes.shared.take()
        let text = Text("a").textScale(.secondary)
        #expect(!UnsupportedNotes.shared.take().contains("textScale"))
        let host = TestHost(VStack {
            Text("b").textScale(.default)
            text
        })
        #expect(host.backend.unsupported == ["textScale: original line metrics"])
        let sizes = host.allViews.compactMap { view -> CGFloat? in
            guard case .text(let value) = view.content else { return nil }
            return value.font.size
        }
        #expect(sizes.count == 2 && sizes[0] > sizes[1])
    }
}
