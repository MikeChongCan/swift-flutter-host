import Foundation
import SwiftUIHeadless
import Testing

@MainActor
struct PhoneLargeTitleVisibilityTests {
    @Test func collapsedTitleExposesTheListRowBelowTheToolbar() throws {
        let host = TestHost(NavigationStack {
            List {
                ForEach(0..<40, id: \.self) { index in Text("Row \(index)") }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
        }, interfaceFamily: .phone)
        let first = try #require(host.view(withText: "Row 0")).absoluteFrame
        let second = try #require(host.view(withText: "Row 1")).absoluteFrame
        #expect(second.midY - first.midY == 52)

        // Each first visible card occupies y=54...106, the band exposed
        // when a 106 point bar collapses to 54 points.
        for (index, y) in [(0, CGFloat(52)), (1, 104)] {
            host.scroll(to: CGPoint(x: 0, y: y))
            let row = try #require(host.view(withText: "Row \(index)"))
            #expect(row.absoluteFrame.midY - y == first.midY - 52)
            #expect(!host.texts.contains("Row 39"))
        }
        #expect(!host.texts.contains("Row 0"))
    }

    @Test func collapseHidesDescendersWithoutMovingTheScrollViewport() throws {
        let host = TestHost(NavigationStack {
            ScrollView { Text("Content").frame(height: 1600) }
                .navigationTitle("Spring")
                .navigationBarTitleDisplayMode(.large)
        }, interfaceFamily: .phone)
        let viewport = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
        let original = viewport.absoluteFrame
        let expanded = try #require(host.view(withText: "Spring")).absoluteFrame

        // At the default text size the large title moves 52 points, leaving
        // 10 points of its background between the action row and content.
        for y in [CGFloat(30), 52, 160, 0] {
            host.scroll(to: CGPoint(x: 0, y: y))
            let painted = host.views(withText: "Spring").filter { view in
                !sequence(first: view, next: { $0.superview }).contains { $0.content == .effect(.opacity(0)) }
            }
            #expect(painted.count == 1)
            let title = try #require(painted.first)
            if y >= 52 {
                #expect(title.absoluteFrame.midY == 22)
            } else {
                #expect(title.absoluteFrame.minY == expanded.minY - y)
            }
            #expect(viewport.absoluteFrame == original)
        }
    }
}
