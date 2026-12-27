import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@Observable
final class ScrollLog {
    var events: [String] = []
}

@MainActor
@Suite(.serialized)
struct ScrollFeatureTests {
    private func scrollNode(_ host: TestHost) -> HeadlessView {
        host.allViews.first { if case .scrollView = $0.content { true } else { false } }!
    }

    @Test func contentMarginsInsetScrollContent() {
        let host = TestHost(
            ScrollView { Color.red.frame(height: 50) }.contentMargins(10).frame(width: 200, height: 100),
            size: CGSize(width: 200, height: 100)
        )
        let fill = host.allViews.first { if case .color = $0.content { true } else { false } }!
        #expect(fill.frame == CGRect(x: 10, y: 10, width: 180, height: 50))
        guard case .scrollView(let model) = scrollNode(host).content else { Issue.record("no scroll view"); return }
        #expect(model.contentSize.height + model.contentOrigin.y == 70)
    }

    @Test func scrollConfigurationReachesScrollView() {
        let host = TestHost(
            ScrollView { Text("x") }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.bottom)
                .scrollClipDisabled(),
            size: CGSize(width: 100, height: 100)
        )
        guard case .scrollView(let model) = scrollNode(host).content else { Issue.record("no scroll view"); return }
        #expect(model.verticalIndicator == .hidden && model.horizontalIndicator == .hidden)
        #expect(model.verticalBounce == .basedOnSize)
        #expect(model.initialAnchor == .bottom)
        #expect(!model.clipsContent)
    }

    @Test func scrollTransitionFollowsViewport() {
        let host = TestHost(
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<4) { index in
                        Color.blue.frame(height: 100)
                            .scrollTransition { effect, phase in effect.opacity(phase.isIdentity ? 1 : 0) }
                    }
                }
            }
            .frame(width: 100, height: 200),
            size: CGSize(width: 100, height: 200)
        )
        func opacities() -> [Double] {
            host.allViews.compactMap { if case .effect(.opacity(let value)) = $0.content { value } else { nil } }
        }
        #expect(opacities() == [1, 1, 0, 0])
        host.scroll(to: CGPoint(x: 0, y: 50))
        // Rows half out of the viewport are half way through their transition.
        #expect(opacities() == [0.5, 1, 0.5, 0])
    }

    @Test func scrollVisibilityAndTargetsAreReported() {
        let log = ScrollLog()
        let host = TestHost(
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { index in
                        Color.blue.frame(height: 100)
                            .onScrollVisibilityChange { visible in log.events.append("\(index) \(visible)") }
                    }
                }
            }
            .onScrollTargetVisibilityChange(idType: Int.self) { ids in log.events.append("targets \(ids)") }
            .frame(width: 100, height: 200),
            size: CGSize(width: 100, height: 200)
        )
        host.scroll(to: CGPoint(x: 0, y: 1))  // reports geometry after the first layout
        #expect(log.events.contains("0 true") && log.events.contains("1 true") && !log.events.contains("2 true"))
        #expect(log.events.contains("targets [0, 1]"))
        log.events.removeAll()
        host.scroll(to: CGPoint(x: 0, y: 200))
        #expect(log.events.contains("0 false") && log.events.contains("2 true") && log.events.contains("3 true"))
        #expect(log.events.contains("targets [2, 3]"))
    }

    @Test func equivalentBuiltInTargetsKeepTheSameScrollConfiguration() {
        func configuration(_ behavior: some ScrollTargetBehavior) -> ScrollConfiguration {
            var result = ScrollConfiguration()
            result.targetBehavior = ScrollTargetAdjustment(behavior)
            return result
        }
        #expect(configuration(.paging) == configuration(.paging))
        #expect(configuration(.viewAligned) == configuration(.viewAligned))
        #expect(configuration(.viewAligned) != configuration(.viewAligned(limitBehavior: .alwaysByOne)))
        #expect(configuration(.viewAligned) != configuration(.viewAligned(anchor: .center)))
        #expect(configuration(.paging) != configuration(.viewAligned))
    }

    @Test func pagingSnapsToPagesAndPhasesAreReported() {
        let log = ScrollLog()
        let host = TestHost(
            ScrollView { Color.red.frame(height: 1000) }
                .scrollTargetBehavior(.paging)
                .onScrollPhaseChange { old, new in log.events.append("\(old)->\(new)") }
                .frame(width: 100, height: 200),
            size: CGSize(width: 100, height: 200)
        )
        let actions = scrollNode(host).node!.actions
        #expect(actions.scrollSnapTarget?(CGPoint(x: 0, y: 290)) == CGPoint(x: 0, y: 200))
        #expect(actions.scrollSnapTarget?(CGPoint(x: 0, y: 310)) == CGPoint(x: 0, y: 400))
        #expect(actions.scrollSnapTarget?(CGPoint(x: 0, y: 950)) == CGPoint(x: 0, y: 800))
        actions.scrollPhase?(.interacting)
        actions.scrollPhase?(.idle)
        #expect(log.events == ["idle->interacting", "interacting->idle"])
    }

    @Test func layoutTargetsIncludeAnonymousChildrenAndExcludeNestedRows() {
        let host = TestHost(ScrollView {
            VStack(spacing: 10) {
                Color.red.frame(height: 90)
                VStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in Color.blue.frame(height: 30) }
                }.scrollTargetLayout()
                Color.red.frame(height: 90)
            }.scrollTargetLayout()
        }.scrollTargetBehavior(.viewAligned), size: CGSize(width: 100, height: 80), interfaceFamily: .phone)
        let snap = scrollNode(host).node!.actions.scrollSnapTarget
        #expect(snap?(CGPoint(x: 0, y: 139))?.y == 100)
        #expect(snap?(CGPoint(x: 0, y: 165))?.y == 200)
    }

    @Test func scrollPositionFollowsTheUserWithoutReissuingAJump() {
        let selected = LastValue<Int>()
        let binding = Binding<Int?>(get: { selected.value }, set: { selected.value = $0 })
        let host = TestHost(ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(0..<20, id: \.self) { _ in Color.red.frame(height: 90) }
            }.scrollTargetLayout()
        }.scrollPosition(id: binding), size: CGSize(width: 100, height: 300), interfaceFamily: .phone)
        #expect(selected.value == nil)
        host.scroll(to: CGPoint(x: 0, y: 120))
        #expect(selected.value == 1)
        #expect(scrollNode(host).contentOffset.y == 120)
    }

    @Test func aTargetBehaviorCanUseVelocityAndTheOriginalOffset() throws {
        struct Step: ScrollTargetBehavior {
            func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
                target.rect.origin.y = context.originalTarget.rect.minY + (context.velocity.dy > 0 ? 100 : -100)
            }
        }
        let host = TestHost(ScrollView { Color.red.frame(height: 1000) }
            .scrollTargetBehavior(Step()), size: CGSize(width: 100, height: 200), interfaceFamily: .phone)
        let node = try #require(scrollNode(host).node)
        host.scroll(to: CGPoint(x: 0, y: 200))
        node.actions.scrollPhase?(.tracking)
        host.scroll(to: CGPoint(x: 0, y: 230))
        node.actions.settleScroll?(CGPoint(x: 0, y: 700), CGVector(dx: 0, dy: 2000))
        host.flush()
        guard case .scrollView(let model) = node.content else { Issue.record("no scroll view"); return }
        #expect(model.requestedOffset?.y == 300 && model.animatesScrollRequest)
    }

    @Test func aPositionKeepsItsRequestedEdgeUntilTheUserScrolls() {
        let stored = LastValue<ScrollPosition>()
        stored.value = ScrollPosition(idType: Int.self, edge: .bottom)
        let binding = Binding<ScrollPosition>(get: { stored.value! }, set: { stored.value = $0 })
        let host = TestHost(ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { _ in Color.red.frame(height: 100) }
            }.scrollTargetLayout()
        }.scrollPosition(binding), size: CGSize(width: 100, height: 200), interfaceFamily: .phone)
        #expect(stored.value?.edge == .bottom)
        #expect(scrollNode(host).contentOffset.y == 800)
        host.scroll(to: CGPoint(x: 0, y: 450))
        #expect(stored.value?.isPositionedByUser == true)
        #expect(stored.value?.viewID(type: Int.self) == 4)
        #expect(stored.value?.edge == nil && stored.value?.point == nil)
    }

    @Test func refreshRunsOnceAndMovesTheLargeTitleWithTheRows() async throws {
        let count = LastValue<Int>()
        let host = TestHost(NavigationStack {
            List { Text("Row") }
                .navigationTitle("Title")
                .refreshable { count.value = (count.value ?? 0) + 1 }
        }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Title"))
        let initial = title.absoluteFrame.minY
        let refresh = try #require(scrollNode(host).node?.actions.refresh)
        refresh()
        refresh()
        host.scroll(to: CGPoint(x: 0, y: -60))
        #expect(title.absoluteFrame.minY == initial + 60)
        // The action can return before the task resumes to clear the spinner.
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            await Task.yield()
            host.flush()
            if case .scrollView(let model) = scrollNode(host).content, !model.isRefreshing {
                #expect(count.value == 1)
                return
            }
        } while ContinuousClock.now < deadline
        Issue.record("Refresh did not settle after the action returned")
    }

    @Test func visualEffectUsesGeometry() {
        let host = TestHost(
            Color.red.frame(width: 50, height: 40).visualEffect { effect, proxy in effect.offset(y: proxy.size.height) },
            size: CGSize(width: 100, height: 100)
        )
        let transforms = host.allViews.compactMap { view -> CGSize? in
            if case .effect(.transform(let offset, _, _, _)) = view.content { return offset } else { return nil }
        }
        #expect(transforms == [CGSize(width: 0, height: 40)])
    }

    /// `GeometryProxy.bounds(of: .scrollView)`: the visible region in the view's own coordinates
    /// (what ComponentKit's lazy stack plans from); nil outside a scroll view.
    @Test func boundsOfScrollViewIsTheVisibleRegionInLocalCoordinates() {
        final class Box { var bounds: CGRect?? = .none; var outside: CGRect?? = .none }
        let box = Box()
        let host = TestHost(VStack(spacing: 0) {
            Color.blue.frame(height: 20)
                .onGeometryChange(for: CGRect?.self) { $0.bounds(of: .scrollView) } action: { box.outside = .some($0) }
            ScrollView {
                VStack(spacing: 0) {
                    Color.red.frame(height: 100)
                    Color.green.frame(height: 1000)
                        .onGeometryChange(for: CGRect?.self) { $0.bounds(of: .scrollView) } action: { box.bounds = .some($0) }
                }
            }
        }, size: CGSize(width: 200, height: 320))
        #expect(box.outside == .some(nil))
        #expect(box.bounds == .some(CGRect(x: 0, y: -100, width: 200, height: 300)))
        host.scroll(to: CGPoint(x: 0, y: 250), scrollViewAt: 0)
        #expect(box.bounds == .some(CGRect(x: 0, y: 150, width: 200, height: 300)))
    }

    /// The scroll view owns its offset: content that changes size above or below the visible part
    /// while (or after) the user scrolls never moves it back, and an explicit `scrollTo` applies once.
    /// (Apple's SwiftUI re-applied a stale offset when a lazy stack's content changed mid-scroll,
    /// and the page bounced back.)
    @Test func contentChangesNeverMoveTheOffsetBack() {
        struct Screen: View {
            let model: ScrollHeights
            let lazy: Bool
            var body: some View {
                ScrollViewReader { proxy in
                    VStack(spacing: 0) {
                        Button("Jump") { proxy.scrollTo(50, anchor: .top) }
                        ScrollView {
                            if lazy {
                                LazyVStack(spacing: 0) { rows }
                            } else {
                                VStack(spacing: 0) { rows }
                            }
                        }
                    }
                }
            }
            var rows: some View {
                ForEach(0..<100, id: \.self) { index in
                    Text("row \(index)").frame(height: model.heights[index] ?? 40)
                }
            }
        }
        for lazy in [false, true] {
            let model = ScrollHeights()
            let host = TestHost(Screen(model: model, lazy: lazy), size: CGSize(width: 300, height: 400))
            let scroll = scrollNode(host)
            host.tap("Jump")
            #expect(scroll.contentOffset.y == 2000)
            // The user scrolls on; rows above and below change size, a few times.
            host.scroll(by: CGPoint(x: 0, y: 30), frames: 10)
            #expect(scroll.contentOffset.y == 2300)
            model.heights[10] = 140
            host.flush()
            model.heights[90] = 10
            host.flush()
            host.scroll(by: CGPoint(x: 0, y: 5), frames: 2)
            model.heights[11] = 90
            host.flush()
            #expect(scroll.contentOffset.y == 2310)
        }
    }
}

@Observable
final class ScrollHeights {
    var heights: [Int: CGFloat] = [:]
}
