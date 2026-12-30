import Foundation
import Testing
import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct LayoutDirectionTests {
    @Test func stacksFramesPaddingAndOffsetsFollowLiveDirection() {
        let host = TestHost(
            HStack(spacing: 9) {
                Color.red.frame(width: 30, height: 20).accessibilityIdentifier("first")
                Color.green.frame(width: 50, height: 20).accessibilityIdentifier("second")
            }
            .padding(.leading, 7)
            .overlay(alignment: .bottomTrailing) {
                Color.blue.frame(width: 11, height: 8).accessibilityIdentifier("badge").offset(x: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading),
            size: CGSize(width: 200, height: 60)
        )
        func x(_ id: String) -> CGFloat? {
            host.allViews.first { $0.accessibility?.identifier == id }?.absoluteFrame.minX
        }
        #expect(x("first") == 7)
        #expect(x("second") == 46)
        #expect(x("badge") == 93)
        host.graph.setEnvironment { $0.layoutDirection = .rightToLeft }
        host.flush()
        #expect(x("first") == 163)
        #expect(x("second") == 104)
        #expect(x("badge") == 96)
    }

    @Test func customLayoutReceivesAndPlacesInLocalDirection() {
        struct Shelf: Layout {
            func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
                CGSize(width: 170, height: 44)
            }

            func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
                let gap: CGFloat = subviews[0..<subviews.count].layoutDirection == .rightToLeft ? 22 : 8
                var x = bounds.minX
                for item in subviews {
                    item.place(at: CGPoint(x: x, y: bounds.minY), proposal: .unspecified)
                    x += item.sizeThatFits(.unspecified).width + gap
                }
            }
        }

        let host = TestHost(Shelf {
            Color.red.frame(width: 42, height: 30).accessibilityIdentifier("first")
            Color.blue.frame(width: 70, height: 30).accessibilityIdentifier("second")
        }.environment(\.layoutDirection, .rightToLeft), size: CGSize(width: 170, height: 44))
        func x(_ id: String) -> CGFloat? {
            host.allViews.first { $0.accessibility?.identifier == id }?.absoluteFrame.minX
        }
        #expect(x("first") == 128)
        #expect(x("second") == 36)
    }

    @Test func horizontalScrollStartsAtItsLogicalLeadingEdge() throws {
        let host = TestHost(ScrollView(.horizontal) {
            Color.red.frame(width: 80, height: 40).accessibilityIdentifier("picture")
        }.environment(\.layoutDirection, .rightToLeft), size: CGSize(width: 120, height: 40), interfaceFamily: .phone)
        #expect(host.allViews.first { $0.accessibility?.identifier == "picture" }?.absoluteFrame.minX == 40)
        host.resize(to: CGSize(width: 50, height: 40))
        let scroll = try #require(host.allViews.compactMap { view -> ResolvedScrollView? in
            if case .scrollView(let scroll) = view.content { return scroll }
            return nil
        }.first)
        #expect(scroll.contentOrigin.x == 0)
        #expect(scroll.initialAnchor == .topTrailing)
    }
}
