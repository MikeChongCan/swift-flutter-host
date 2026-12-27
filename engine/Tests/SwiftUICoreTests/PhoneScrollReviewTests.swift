import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PhoneScrollReviewTests {
    private func phone<V: View>(_ view: V, insets: EdgeInsets, keyboard: EdgeInsets = EdgeInsets()) -> TestHost {
        TestHost(size: CGSize(width: 800, height: 800), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.setSafeAreaInsets(container: insets, keyboard: keyboard)
            return graph
        }
    }

    @Test func navigationClipsAtExpandedBoundaryWithoutMovingContent() throws {
        let host = phone(NavigationStack {
            Color.blue.ignoresSafeArea().overlay { Text("Center") }
        }, insets: EdgeInsets(top: 59, leading: 13, bottom: 34, trailing: 23))
        let title = try #require(host.view(withText: "Center"))
        let clip = try #require(host.allViews.first {
            if case .effect(.clip) = $0.content { return $0.allDescendants.contains { $0 === title } }
            return false
        })
        let screen = CGRect(x: 0, y: 0, width: 800, height: 800)
        #expect(clip.absoluteFrame == screen)
        #expect(clip.content == .effect(.clip(Rectangle().path(in: screen))))
        #expect(title.absoluteFrame.midX == 395)
        #expect(title.absoluteFrame.midY == 412.5)
    }

    @Test(arguments: [CGFloat(0), CGFloat(12)])
    func fractionalDistancesKeepSystemAndReservedInsets(padding: CGFloat) throws {
        let host = phone(Color.red.ignoresSafeArea().safeAreaPadding([.bottom, .trailing], padding),
                         insets: EdgeInsets(top: 50.1, leading: 50.1, bottom: 34.1, trailing: 34.1))
        let color = try #require(host.allViews.first)
        #expect(abs(color.absoluteFrame.maxY - 800) < 1e-9)
        #expect(abs(color.absoluteFrame.maxX - 800) < 1e-9)
    }

    @Test func horizontalScrollStaysBetweenStatusBarAndKeyboard() throws {
        let host = phone(ScrollView(.horizontal) { Color.red.frame(width: 1000, height: 50) },
                         insets: EdgeInsets(top: 450, leading: 13, trailing: 23),
                         keyboard: EdgeInsets(bottom: 300))
        let scroll = try #require(host.allViews.first)
        #expect(scroll.absoluteFrame == CGRect(x: 0, y: 450, width: 800, height: 50))
        guard case .scrollView(let model) = scroll.content else { Issue.record("Missing scroll"); return }
        #expect(model.indicatorInsets == EdgeInsets(leading: 13, trailing: 23))
    }

    @Test func horizontalPagerForwardsVerticalOffsetToTitle() throws {
        let host = TestHost(NavigationStack {
            ScrollView(.horizontal) {
                ScrollView { Color.red.frame(width: 300, height: 1200) }.frame(width: 300, height: 400)
            }.navigationTitle("Page")
        }, size: CGSize(width: 300, height: 600), interfaceFamily: .phone)
        let large = try #require(host.view(withText: "Page"))
        host.scroll(to: CGPoint(x: 0, y: 80), scrollViewAt: 1)
        #expect(large.accessibility?.isHidden == true)
        #expect(host.views(withText: "Page").contains { $0.accessibility?.isHidden == false })
    }

    @Test func visibilityCallbackDoesNotOutliveScrollView() {
        var calls = 0
        let graph = ViewGraph(rootView: ScrollView { Text("Row").id(1) }
            .onScrollTargetVisibilityChange(idType: Int.self) { _ in calls += 1 },
            backend: HeadlessBackend(interfaceFamily: .phone),
            proposedSize: ProposedViewSize(width: 300, height: 600))
        graph.enqueueAfterUpdate { graph.tearDown() }
        graph.update()
        #expect(calls == 0)
    }
}
