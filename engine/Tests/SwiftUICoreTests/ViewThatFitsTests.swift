import Foundation
import Testing
import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct ViewThatFitsTests {
    /// A narrow proposal makes content taller, like a wrapping paragraph.
    /// The transposed case tests a fixed height with horizontal fitting.
    private struct Adaptive: Layout {
        let horizontal: Bool

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let cross = (horizontal ? proposal.height : proposal.width) ?? 400
            let length: CGFloat = cross < 150 ? 240 : 50
            return horizontal ? CGSize(width: length, height: cross) : CGSize(width: cross, height: length)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }

    @Test func verticalFitUsesAvailableWidthAndSwitchesToScrolling() throws {
        let host = TestHost(ViewThatFits(in: .vertical) {
            ForEach(0..<2) { index in
                Adaptive(horizontal: false) { Text("Option \(index)") }
            }
            ScrollView {
                VStack(spacing: 0) {
                    Color.red.frame(height: 180)
                    Text("Action").frame(height: 40)
                }.padding(.bottom, 30)
            }
        }, size: CGSize(width: 200, height: 100))
        #expect(host.view(withText: "Option 0") != nil)
        host.resize(to: CGSize(width: 100, height: 100))
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { true } else { false } })
        guard case .scrollView(let model) = scroll.content else { return }
        #expect(scroll.frame.height == 100)
        #expect(model.contentSize.height == 250)
        #expect(host.view(withText: "Option 0") == nil)
        host.resize(to: CGSize(width: 200, height: 100))
        #expect(host.view(withText: "Option 0") != nil)
        #expect(host.view(withText: "Action") == nil)
    }

    @Test func wrappedTextCannotHideTheLastControlBehindAnOverlay() throws {
        let host = TestHost(ViewThatFits(in: .vertical) {
            ForEach([24, 20], id: \.self) { size in
                VStack(spacing: 0) {
                    Text("Several words that need more space").font(.system(size: CGFloat(size)))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Next").frame(height: 40)
                }.padding(.bottom, 40)
            }
            ScrollView {
                VStack(spacing: 0) {
                    Text("Several words that need more space").font(.system(size: 24))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Continue").frame(height: 40)
                }.padding(.bottom, 40)
            }
        }.overlay(alignment: .bottom) { Color.blue.frame(height: 32) },
        size: CGSize(width: 140, height: 120))
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { true } else { false } })
        guard case .scrollView(let model) = scroll.content else { return }
        let action = try #require(host.view(withText: "Continue"))
        #expect(model.contentSize.height > scroll.frame.height)
        #expect(action.frame.midY + 20 == model.contentSize.height - 40)
    }

    @Test func fittingBothAxesTestsTheUnconstrainedIdeal() {
        let host = TestHost(ViewThatFits {
            Text("A sentence that wraps")
            Text("Brief")
        }, size: CGSize(width: 80, height: 100))
        #expect(host.view(withText: "Brief") != nil)
    }

    @Test func horizontalFitUsesAvailableHeight() {
        let host = TestHost(ViewThatFits(in: .horizontal) {
            Adaptive(horizontal: true) { Text("Wide") }
            Text("Short")
        }, size: CGSize(width: 100, height: 100))
        #expect(host.view(withText: "Short") != nil)
        #expect(host.view(withText: "Wide") == nil)
    }
}
