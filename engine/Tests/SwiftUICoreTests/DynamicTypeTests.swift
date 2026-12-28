import Foundation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct DynamicTypeTests {
    @Test func textStylesScaleWithDynamicType() throws {
        let host = TestHost(VStack {
            Text("Default")
            Text("Large").dynamicTypeSize(.accessibility1)
            Text("Fixed").font(.system(size: 13)).dynamicTypeSize(.accessibility1)
            Text("Clamped").dynamicTypeSize(...DynamicTypeSize.xxLarge).dynamicTypeSize(.accessibility3)
        })
        let normal = try #require(host.view(withText: "Default")).frame.height
        let large = try #require(host.view(withText: "Large")).frame.height
        let fixed = try #require(host.view(withText: "Fixed")).frame.height
        let clamped = try #require(host.view(withText: "Clamped")).frame.height
        #expect(large > normal * 1.5)
        #expect(fixed == normal)
        #expect(clamped > normal && clamped < large)
    }

    @Test func scaledMetricFollowsDynamicType() throws {
        struct Box: View {
            @ScaledMetric var side: CGFloat = 20
            var body: some View { Color.red.frame(width: side, height: side) }
        }
        let host = TestHost(VStack { Box(); Box().dynamicTypeSize(.xxxLarge) })
        let boxes = host.allViews.filter { if case .color = $0.content { true } else { false } }.map(\.frame.width).sorted()
        #expect(boxes.first == 20)
        #expect(boxes.last == 26.5)
    }

    @Test func scaledMetricUsesTheStylesPitchAndDisplayScale() throws {
        struct Sample: View {
            @ScaledMetric var value: CGFloat

            init(_ base: CGFloat, _ style: Font.TextStyle) {
                _value = ScaledMetric(wrappedValue: base, relativeTo: style)
            }

            var body: some View { Color.red.frame(width: value, height: 1) }
        }

        func width(_ base: CGFloat, _ style: Font.TextStyle, _ size: DynamicTypeSize, _ scale: CGFloat) throws -> CGFloat {
            let host = TestHost(Sample(base, style).dynamicTypeSize(size).environment(\.displayScale, scale))
            let box = try #require(host.allViews.first { if case .color = $0.content { true } else { false } })
            return box.frame.width
        }

        // Measured on iOS 27.3. At accessibility4 headline and body have
        // equal point sizes, yet different baseline pitches.
        let samples: [(Font.TextStyle, CGFloat)] = [
            (.largeTitle, 21.5), (.title, 24), (.title2, 28), (.title3, 30.5),
            (.headline, 30.5), (.body, 33.5), (.callout, 33), (.subheadline, 33),
            (.footnote, 34), (.caption, 36.5), (.caption2, 42),
        ]
        for (style, expected) in samples {
            #expect(try width(13.25, style, .accessibility4, 2) == expected)
        }
        #expect(try width(1, .largeTitle, .large, 3.5) == 1)
        #expect(try width(1, .largeTitle, .accessibility5, 3.5) == 6.0 / 3.5)
        #expect(try width(1, .body, .accessibility5, 3.5) == 10 * (1.0 / 3.5))
        // Half pixels round up, including at the default content size.
        #expect(try width(13.25, .body, .large, 2) == 13.5)
        #expect(try width(13.25, .body, .large, 3) == 13.333333333333332)
        #expect(try width(1, .title, .accessibility2, 3) == 1.6666666666666665)
        #expect(try width(1, .caption, .xSmall, 3) == 0.6666666666666666)
        #expect(try width(1, .caption2, .accessibility5, 3) == 3.6666666666666665)
    }

    @Test func fontScaleMapsToNearestSize() {
        #expect(DynamicTypeSize(fontScale: 1) == .large)
        #expect(DynamicTypeSize(fontScale: 1.3) == .xxxLarge)
        #expect(DynamicTypeSize(fontScale: 0.89) == .small)
        #expect(DynamicTypeSize.accessibility2.isAccessibilitySize)
    }
}
