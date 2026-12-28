import Foundation
import Testing
import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct SafeAreaTests {
    private func phone<Content: View>(_ content: Content, direction: LayoutDirection = .leftToRight,
                                      container: EdgeInsets, keyboard: EdgeInsets = EdgeInsets()) -> (ViewGraph, HeadlessBackend) {
        let backend = HeadlessBackend(interfaceFamily: .phone)
        var environment = EnvironmentValues()
        environment.layoutDirection = direction
        let graph = ViewGraph(rootView: content, backend: backend, environment: environment,
                              proposedSize: ProposedViewSize(width: 200, height: 300))
        graph.setSafeAreaInsets(container: container, keyboard: keyboard)
        graph.update()
        return (graph, backend)
    }

    @Test func keyboardOverlapsContainerAndUpdatesInPlace() {
        let container = EdgeInsets(top: 20, leading: 4, bottom: 12, trailing: 8)
        let (graph, backend) = phone(Color.red.background(Color.blue), container: container,
                                     keyboard: EdgeInsets(bottom: 100))
        #expect(graph.rootFrame == CGRect(x: 4, y: 20, width: 188, height: 180))
        #expect(backend.root.allDescendants.map(\.frame) == [CGRect(x: 0, y: 0, width: 200, height: 300), graph.rootFrame])
        graph.setSafeAreaInsets(container: container, keyboard: EdgeInsets())
        graph.update()
        #expect(graph.rootFrame == CGRect(x: 4, y: 20, width: 188, height: 268))
        graph.setProposedSize(ProposedViewSize(width: 300, height: 200))
        graph.setSafeAreaInsets(container: EdgeInsets(leading: 22), keyboard: EdgeInsets())
        graph.update()
        #expect(graph.rootFrame == CGRect(x: 22, y: 0, width: 278, height: 200))
        #expect(backend.root.allDescendants.first?.frame == CGRect(x: 0, y: 0, width: 300, height: 200))
    }

    @Test func ignoringOneRegionPreservesTheOther() {
        let (graph, backend) = phone(Color.red.ignoresSafeArea(.keyboard, edges: .bottom)
            .ignoresSafeArea(.container, edges: .top), container: EdgeInsets(top: 20, bottom: 12),
            keyboard: EdgeInsets(bottom: 100))
        #expect(backend.root.allDescendants.first?.frame == CGRect(x: 0, y: 0, width: 200, height: 288))
        #expect(backend.unsupported.isEmpty)
        graph.setSafeAreaInsets(container: EdgeInsets(top: 20, bottom: 12), keyboard: EdgeInsets())
        graph.update()
        #expect(backend.root.allDescendants.first?.frame == CGRect(x: 0, y: 0, width: 200, height: 288))
    }

    @Test func geometryReportsOnlyAdjacentEdgesAndUsesLogicalDirection() {
        let (graph, backend) = phone(GeometryReader { proxy in
            Color.red.frame(width: proxy.safeAreaInsets.leading, height: proxy.safeAreaInsets.top)
            GeometryReader { inner in
                Color.blue.frame(width: inner.safeAreaInsets.leading + 1, height: inner.safeAreaInsets.top + 1)
            }.padding(30)
        }, direction: .rightToLeft, container: EdgeInsets(top: 20, leading: 10, trailing: 5))
        #expect(graph.rootFrame.minX == 5)
        #expect(backend.root.allDescendants.map(\.frame.size) == [CGSize(width: 10, height: 20), CGSize(width: 1, height: 1)])
        graph.setSafeAreaInsets(container: EdgeInsets(top: 10, leading: 4, trailing: 8), keyboard: EdgeInsets())
        graph.update()
        #expect(backend.root.allDescendants.first?.frame.size == CGSize(width: 4, height: 10))
    }

    @Test func fixedFrameIncludingInsetsFillsTheHostOnce() {
        let (graph, backend) = phone(GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            Color.red
                .frame(width: proxy.size.width + insets.leading + insets.trailing,
                       height: proxy.size.height + insets.top + insets.bottom)
                .ignoresSafeArea()
        }, container: EdgeInsets(top: 40, leading: 16, bottom: 12, trailing: 8))
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        #expect(backend.root.allDescendants.first?.frame == bounds)
        graph.setSafeAreaInsets(container: EdgeInsets(bottom: 24), keyboard: EdgeInsets())
        graph.update()
        #expect(backend.root.allDescendants.first?.frame == bounds)
    }

    @Test func nestedInsetsReserveMeasuredSpaceAndSpacingOnce() {
        let (graph, backend) = phone(Color.red
            .safeAreaPadding(.top, 5)
            .safeAreaInset(edge: .top, alignment: .trailing, spacing: 3) {
                Color.blue.frame(width: 30, height: 10)
            }
            .safeAreaInset(edge: .leading, spacing: 2) {
                Color.green.frame(width: 8)
            }, direction: .rightToLeft, container: EdgeInsets(top: 20, leading: 10, bottom: 12, trailing: 5))
        #expect(graph.rootFrame == CGRect(x: 5, y: 20, width: 185, height: 268))
        #expect(backend.root.allDescendants.map(\.frame) == [
            CGRect(x: 5, y: 38, width: 175, height: 250),
            CGRect(x: 5, y: 20, width: 30, height: 10),
            CGRect(x: 182, y: 20, width: 8, height: 268)
        ])
    }

    @Test func paddingInsideStackReservesSpaceAtLocalEdges() throws {
        let (graph, backend) = phone(VStack(spacing: 0) {
            Color.blue.frame(height: 40)
            ScrollView { Color.red.frame(height: 400) }
                .safeAreaPadding(.top, 10)
                .safeAreaPadding(.top, 5)
        }, container: EdgeInsets(top: 20))
        let scroll = try #require(backend.root.allDescendants.first { if case .scrollView = $0.content { true } else { false } })
        #expect(scroll.frame == CGRect(x: 0, y: 60, width: 200, height: 240))
        guard case .scrollView(let model) = scroll.content else { Issue.record("Expected a scroll view"); return }
        #expect(model.contentOrigin.y == 15)
        #expect(model.indicatorInsets.top == 15)
        graph.setSafeAreaInsets(container: EdgeInsets(top: 30), keyboard: EdgeInsets())
        graph.update()
        #expect(scroll.frame == CGRect(x: 0, y: 70, width: 200, height: 230))
    }

    @Test func localDirectionMapsIgnoredEdgesWithoutFlippingTheHost() {
        let (graph, backend) = phone(Color.red.ignoresSafeArea(.container, edges: .leading)
            .environment(\.layoutDirection, .rightToLeft), container: EdgeInsets(leading: 5, trailing: 12))
        #expect(graph.rootFrame.minX == 5)
        #expect(backend.root.allDescendants.first?.frame == CGRect(x: 5, y: 0, width: 195, height: 300))
    }

    @Test func scrollViewportExtendsBehindBarsAndContentStopsAtBothEdges() throws {
        let (graph, backend) = phone(ScrollView {
            Color.red.frame(height: 500)
        }.scrollTargetBehavior(.paging)
            .safeAreaPadding(.bottom, 8)
            .safeAreaInset(edge: .top, spacing: 2) { Color.blue.frame(height: 38) },
            container: EdgeInsets(top: 20, bottom: 12))
        let scroll = try #require(backend.root.allDescendants.first)
        #expect(scroll.frame == CGRect(x: 0, y: 0, width: 200, height: 300))
        guard case .scrollView(let model) = scroll.content else { Issue.record("Expected a scroll view"); return }
        #expect(model.contentOrigin == CGPoint(x: 0, y: 60))
        #expect(model.indicatorInsets == EdgeInsets(top: 60, bottom: 20))
        #expect(model.contentOrigin.y + model.contentSize.height == 580)
        #expect(scroll.node?.actions.scrollSnapTarget?(CGPoint(x: 0, y: 500))?.y == 280)
        graph.setSafeAreaInsets(container: EdgeInsets(top: 20, bottom: 12), keyboard: EdgeInsets(bottom: 100))
        graph.update()
        guard case .scrollView(let updated) = scroll.content else { Issue.record("Expected a scroll view"); return }
        #expect(updated.indicatorInsets == EdgeInsets(top: 60, bottom: 108))
        #expect(updated.contentOrigin.y + updated.contentSize.height == 668)
    }
}
