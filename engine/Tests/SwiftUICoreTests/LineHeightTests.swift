import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct LineHeightTests {
    @Test func exactHeightOverridesTheOuterValue() {
        for points in [0, -5, 24] as [CGFloat] {
            let host = TestHost(Text("One").lineHeight(.exact(points: points)).lineHeight(.exact(points: 40)),
                                interfaceFamily: .phone)
            let size = host.graph.sizeThatFits(.unspecified)
            #expect(size.width > 0)
            #expect(size.height == points)
        }
    }

    @Test func negativeHeightCollapsesTwoLinesAndReversesThree() {
        for (string, height) in [("One\nTwo", 0), ("One\nTwo\nThree", -15)] {
            let host = TestHost(Text(string).lineHeight(.exact(points: -5)), interfaceFamily: .phone)
            #expect(host.graph.sizeThatFits(.unspecified).height == CGFloat(height))
        }
    }

    @Test func nonfiniteHeightsReplaceTheOuterHeightWithoutInvalidGeometry() throws {
        for points in [CGFloat.nan, .infinity] {
            let host = TestHost(Text("One").lineHeight(.exact(points: points)).lineHeight(.exact(points: 40)),
                                interfaceFamily: .phone)
            let size = host.graph.sizeThatFits(ProposedViewSize(width: 200, height: 100))
            #expect(size.height == 100)
            let view = try #require(host.view(withText: "One"))
            guard case .text(let text) = view.content else { return }
            #expect(text.exactLineHeight == (points.isNaN ? nil : 0))
            #expect(host.graph.sizeThatFits(.infinity).height.isInfinite)
        }
    }

    @Test func firstLayoutAtZeroDoesNotFreezeTheTextSize() {
        struct Content: View {
            @State var height: CGFloat = 0
            var body: some View {
                VStack {
                    Text("Resizable").lineHeight(.exact(points: height))
                    Button("Resize") { height = 30 }
                }
            }
        }
        let host = TestHost(Content(), interfaceFamily: .phone)
        #expect(host.view(withText: "Resizable")?.frame.height == 0)
        host.tap("Resize")
        #expect(host.view(withText: "Resizable")?.frame.height == 30)
    }
}
