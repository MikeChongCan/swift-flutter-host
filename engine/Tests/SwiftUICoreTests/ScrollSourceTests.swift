import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct ScrollSourceTests {
    @Test func movingWithinTheSamePageDoesNotRebuildPreferenceBags() throws {
        final class Counter: AttributeGraphTracer {
            var bags = 0
            func attributeDidEvaluate(_ attribute: AnyAttribute, changed: Bool) {
                if attribute is Attribute<PreferenceBag> { bags += 1 }
            }
        }
        let host = TestHost(NavigationStack {
            VStack {
                ScrollView { Color.blue.frame(height: 2400) }
                    .navigationTitle("Cards")
                    .toolbar { ToolbarItem(placement: .bottomBar) { Button("Browse") {} } }
            }
        }, interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Cards"))
        let start = title.absoluteFrame
        let counter = Counter()
        host.graph.graph.tracer = counter
        host.scroll(to: CGPoint(x: 0, y: 18))
        #expect(title.absoluteFrame.minY == start.minY - 18)
        host.scroll(to: CGPoint(x: 0, y: 120))
        #expect(title.accessibility?.isHidden == true)
        counter.bags = 0
        host.scroll(by: CGPoint(x: 0, y: 1), frames: 10)
        #expect(counter.bags == 0)
    }

    @Test func replacingTheVerticalScrollInsideAPagerReplacesItsSource() throws {
        struct Page: View {
            @State var swapped = false
            var body: some View {
                NavigationStack {
                    ScrollView(.horizontal) {
                        if swapped {
                            ScrollView { Color.green.frame(width: 400, height: 2400) }
                        } else {
                            ScrollView { Color.blue.frame(width: 400, height: 2400) }
                        }
                    }
                    .navigationTitle("Cards")
                    .toolbar { Button("Swap") { swapped.toggle() } }
                }
            }
        }
        let host = TestHost(Page(), interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Cards"))
        let start = title.absoluteFrame
        for _ in 0..<3 {
            host.scroll(to: CGPoint(x: 50, y: 0))
            #expect(title.absoluteFrame == start)
            host.scroll(to: CGPoint(x: 0, y: 32), scrollViewAt: 1)
            #expect(title.absoluteFrame.minY == start.minY - 32)
            host.tap("Swap")
            #expect(title.absoluteFrame == start)
            #expect(!host.graph.needsUpdate)
        }
    }

    @Test func automaticSearchDrawerTracksTheOffsetInBothDirections() {
        let host = TestHost(NavigationStack {
            ScrollView { Color.blue.frame(height: 2400) }
                .navigationTitle("Cards")
                .searchable(text: .constant(""), placement: .navigationBarDrawer)
        }, interfaceFamily: .phone)
        for y in [CGFloat(0), 8, 9, 250, 40, 9, 8, 0] {
            host.scroll(to: CGPoint(x: 0, y: y))
            let visible = host.allViews.contains { if case .textField = $0.content { return true }; return false }
            #expect(visible == (y <= 8))
        }
    }
}
