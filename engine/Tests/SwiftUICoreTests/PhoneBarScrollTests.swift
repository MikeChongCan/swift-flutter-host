import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneBarScrollTests {
    private func barCalls(_ host: TestHost) -> Int {
        host.tracer.count(.body) { $0.hasSuffix("/_PhoneNavigationBar") }
    }

    private func topInset(_ host: TestHost) throws -> CGFloat {
        try #require(host.allViews.compactMap { view -> CGFloat? in
            if case .scrollView(let scroll) = view.content { return scroll.indicatorInsets.top }
            return nil
        }.first)
    }

    @Test(arguments: [false, true])
    func stableBarSkips120ScrollTicks(inline: Bool) throws {
        let host = TestHost(NavigationStack {
            List {
                ForEach(0..<1200, id: \.self) { index in Text("Card \(index)") }
            }
            .listStyle(.plain)
            .navigationTitle("Cards")
            .navigationBarTitleDisplayMode(inline ? .inline : .large)
            .toolbar { ToolbarItem(placement: .bottomBar) { Button("Browse") {} } }
        }, interfaceFamily: .phone)
        try #require(barCalls(host) > 0)
        host.scroll(to: CGPoint(x: 0, y: 80))
        host.resetTrace()
        host.scroll(by: CGPoint(x: 0, y: 16), frames: 120)
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
        #expect(scroll.contentOffset.y == 2000)
        #expect(!host.texts.contains("Card 0"))
        #expect(barCalls(host) == 0)
        #expect(!host.graph.needsUpdate)
    }

    @Test(arguments: [DynamicTypeSize.large, .accessibility1, .accessibility5])
    func titleTracksPartialTravelAndReversesAcrossZero(size: DynamicTypeSize) throws {
        let host = TestHost(NavigationStack {
            ScrollView { Color.blue.frame(height: 2400) }.navigationTitle("Title")
        }.dynamicTypeSize(size), interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Title"))
        let start = title.absoluteFrame.minY
        let travel = PhoneMetrics.Bar.largeTitleHeight(size) - PhoneMetrics.inlineBarGap
        var inlineFrame: CGRect?
        for y in [-22, 0, 0.5, travel / 2, travel - 0.5, travel, 200, travel + 1, travel - 1, 2, 0, -10, 1] {
            host.scroll(to: CGPoint(x: 0, y: y))
            let visible = host.views(withText: "Title").filter { $0.accessibility?.isHidden == false }
            try #require(visible.count == 1)
            #expect(title.accessibility?.isHidden == (y >= travel))
            if y < travel {
                #expect(abs(title.absoluteFrame.minY - (start - max(0, y))) < 0.001)
            } else {
                // At accessibility sizes the inline row can grow past 44 points.
                if let inlineFrame { #expect(visible[0].absoluteFrame == inlineFrame) }
                inlineFrame = visible[0].absoluteFrame
            }
        }
    }

    @Test func resizingTextRecomputesTravelAtRest() throws {
        let host = TestHost(NavigationStack {
            ScrollView { Color.blue.frame(height: 2400) }.navigationTitle("Title")
        }, interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Title"))
        host.scroll(to: CGPoint(x: 0, y: 64))
        #expect(title.accessibility?.isHidden == true)
        host.graph.setEnvironment { $0.dynamicTypeSize = .accessibility2 }
        host.flush()
        #expect(title.accessibility?.isHidden == false)
        host.graph.setEnvironment { $0.dynamicTypeSize = .large }
        host.flush()
        #expect(title.accessibility?.isHidden == true)
    }

    @Test func hiddenBarDoesNotTrackPartialCollapse() throws {
        struct Page: View {
            @State var hidden = true
            var body: some View {
                NavigationStack {
                    ScrollView { Button("Show") { hidden = false }.frame(height: 1500) }
                        .navigationTitle("Title")
                        .toolbar(hidden ? .hidden : .visible, for: .navigationBar)
                }
            }
        }
        let host = TestHost(Page(), interfaceFamily: .phone)
        host.resetTrace()
        host.scroll(to: CGPoint(x: 0, y: 24))
        #expect(barCalls(host) == 0)
        host.tap("Show")
        let title = try #require(host.view(withText: "Title"))
        let partial = title.absoluteFrame.minY
        host.scroll(to: .zero)
        #expect(title.absoluteFrame.minY == partial + 24)
    }

    @Test(arguments: [false, true])
    func tabsReceiveReversalsBeyondTheCollapsedTitle(stack: Bool) {
        struct Accessory: View {
            @Environment(\.tabViewBottomAccessoryPlacement) var placement
            var body: some View { Text(placement == .inline ? "Compact" : "Expanded") }
        }
        let host = TestHost(TabView {
            Tab("Home", systemImage: "house") {
                if stack {
                    NavigationStack { ScrollView { Color.blue.frame(height: 2400) }.navigationTitle("Home") }
                } else {
                    ScrollView { Color.blue.frame(height: 2400) }
                }
            }
            Tab("Other", systemImage: "book") { Text("Page") }
        }.tabBarMinimizeBehavior(.onScrollDown).tabViewBottomAccessory { Accessory() }, interfaceFamily: .phone)
        for y in [CGFloat(160), 260, 253] {
            host.scroll(to: CGPoint(x: 0, y: y))
            #expect(host.texts.contains("Compact"))
        }
        host.scroll(to: CGPoint(x: 0, y: 252))
        #expect(host.texts.contains("Expanded"))
    }

    @Test(arguments: [ToolbarMinimizationBehavior.onScrollDown, .onScrollUp])
    func directionalBarTracksExtremesBeyondTitleTravel(direction: ToolbarMinimizationBehavior) throws {
        let host = TestHost(NavigationStack {
            ScrollView { Color.blue.frame(height: 2400) }
                .navigationTitle("Title")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarMinimizationBehavior(direction, for: .navigationBar)
        }, interfaceFamily: .phone)
        let inset = try topInset(host)
        let down = direction == .onScrollDown
        host.scroll(to: CGPoint(x: 0, y: 240))
        #expect(try topInset(host) == (down ? 0 : inset))
        host.resetTrace()
        for y in [CGFloat(280), 320, 319, 316, 313] { host.scroll(to: CGPoint(x: 0, y: y)) }
        #expect(barCalls(host) == 0)
        host.scroll(to: CGPoint(x: 0, y: 312))
        #expect(try topInset(host) == (down ? inset : 0))
        host.scroll(to: CGPoint(x: 0, y: 320))
        #expect(try topInset(host) == (down ? 0 : inset))
    }

    @Test func toolbarSearchRestoresOnReversalAndFocus() throws {
        let host = TestHost(NavigationStack {
            ScrollView { Color.blue.frame(height: 2400) }
                .navigationTitle("Find")
                .searchable(text: .constant(""), placement: .toolbarPrincipal)
        }, interfaceFamily: .phone)
        let inset = try topInset(host)
        try #require(inset > 0)
        host.scroll(to: CGPoint(x: 0, y: 160))
        #expect(try topInset(host) == 0)
        host.resetTrace()
        host.scroll(to: CGPoint(x: 0, y: 240))
        host.scroll(to: CGPoint(x: 0, y: 233))
        #expect(try topInset(host) == 0)
        #expect(barCalls(host) == 0)
        host.scroll(to: CGPoint(x: 0, y: 232))
        #expect(try topInset(host) == inset)
        host.scroll(to: CGPoint(x: 0, y: 250))
        #expect(try topInset(host) == 0)
        let input = try #require(host.allViews.first { if case .textField = $0.content { return true }; return false })
        input.node?.actions.focusChanged?(true)
        host.flush()
        #expect(try topInset(host) == inset)
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func inlineSheetTintStopsAtTheGapAndReverses() throws {
        let host = TestHost(Text("Window").sheet(isPresented: .constant(true)) {
            NavigationStack {
                ScrollView { Color.blue.frame(height: 2400) }
                    .navigationTitle("Sheet")
                    .navigationBarTitleDisplayMode(.inline)
            }.presentationDetents([.medium])
        }, interfaceFamily: .phone)
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag?.glassRadius != nil })
        let title = try #require(host.view(withText: "Sheet"))
        func tint() -> Double {
            let frame = title.absoluteFrame
            let point = CGPoint(x: frame.midX, y: frame.midY)
            for view in sheet.allDescendants.reversed() where view.absoluteFrame.contains(point) {
                if case .shape(let shape) = view.content, let fill = shape.fill { return Double(fill.opacity) }
            }
            return 0
        }
        for y in [CGFloat(0), 5, 10, 100, 12, 2, 0] {
            host.resetTrace()
            host.scroll(to: CGPoint(x: 0, y: y))
            #expect(abs(tint() - min(1, y / 10)) < 0.001)
            if y > 10 { #expect(barCalls(host) == 0) }
        }
    }

    @Test func regularColumnsTrackOnlyTheirOwnTitle() throws {
        let host = TestHost(NavigationSplitView {
            ScrollView { Color.blue.frame(height: 2400) }
                .navigationTitle("Left").navigationBarTitleDisplayMode(.large)
        } detail: {
            ScrollView { Color.red.frame(height: 2400) }
                .navigationTitle("Right").navigationBarTitleDisplayMode(.large)
        }, size: CGSize(width: 1280, height: 830), interfaceFamily: .phone)
        let left = try #require(host.view(withText: "Left"))
        let right = try #require(host.view(withText: "Right"))
        let start = right.absoluteFrame
        host.scroll(to: CGPoint(x: 0, y: 160), scrollViewAt: 0)
        #expect(left.accessibility?.isHidden == true)
        #expect(right.absoluteFrame == start)
        host.scroll(to: CGPoint(x: 0, y: 24), scrollViewAt: 1)
        #expect(right.absoluteFrame.minY == start.minY - 24)
        host.resetTrace()
        host.scroll(to: CGPoint(x: 0, y: 200), scrollViewAt: 0)
        #expect(barCalls(host) == 0)
        #expect(right.absoluteFrame.minY == start.minY - 24)
        #expect(!host.graph.needsUpdate)
    }
}
