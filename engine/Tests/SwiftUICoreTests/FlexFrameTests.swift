import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct FlexFrameTests {
    private final class FixedChild: LayoutComputer {
        let side: CGFloat

        init(_ side: CGFloat, tracer: UpdateTracer) {
            self.side = side
            super.init(path: nil, tracer: tracer)
        }

        override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
            CGSize(width: side, height: side)
        }
    }

    @Test func unspecifiedAxesUseTheIdealOrAnActiveBound() {
        let tracer = UpdateTracer()
        func check(_ side: CGFloat, min: CGFloat? = nil, ideal: CGFloat? = nil, max: CGFloat? = nil,
                   size: CGFloat, placed: CGFloat?) {
            let layout = _FlexFrameLayout(minWidth: min, idealWidth: ideal, maxWidth: max,
                                          minHeight: min, idealHeight: ideal, maxHeight: max, alignment: .center)
            let child = FixedChild(side, tracer: tracer)
            let frame = FlexFrameComputer(layout: layout, child: child, path: ViewPath("frame"), tracer: tracer)
            let measured = frame.sizeThatFits(.unspecified)
            #expect(child.answeredSizes.first?.0 == ProposedViewSize(width: ideal, height: ideal))
            #expect(measured == CGSize(width: size, height: size))
            let geometry = ViewGeometry(origin: .zero, size: measured, proposal: .unspecified)
            let result = frame.placeChild(in: geometry, child: child)
            #expect(result.proposal == ProposedViewSize(width: placed, height: placed))
            #expect(result.origin == CGPoint(x: (size - side) / 2, y: (size - side) / 2))
        }

        check(40, min: 100, size: 100, placed: 100)
        check(100, min: 100, size: 100, placed: 100)
        check(120, min: 100, size: 120, placed: nil)
        check(40, max: 300, size: 40, placed: nil)
        check(300, max: 300, size: 300, placed: 300)
        check(350, max: 300, size: 300, placed: 300)
        check(40, min: 100, max: 300, size: 100, placed: 100)
        check(120, min: 100, max: 300, size: 120, placed: nil)
        check(40, ideal: 150, size: 150, placed: 150)
        check(40, min: 100, ideal: 150, size: 150, placed: 150)
        check(220, min: 100, ideal: 150, size: 150, placed: 150)
    }

    @Test func scrollContentDistributesTheMinimumHeightToTheSpacer() throws {
        let host = TestHost(ScrollView {
            VStack(spacing: 0) {
                Text("First")
                Spacer(minLength: 12)
                Text("Last")
            }.frame(minHeight: 400, alignment: .leading)
        }, size: CGSize(width: 200, height: 500))
        let first = try #require(host.view(withText: "First"))
        let last = try #require(host.view(withText: "Last"))
        #expect(first.absoluteFrame.minY == 0)
        #expect(last.absoluteFrame.maxY == 400)
    }
}
