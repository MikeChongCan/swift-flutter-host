import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneUnavailableTests {
    @Test func centersInTheSpaceBelowNavigation() throws {
        var taps = 0
        let host = TestHost(NavigationStack {
            List { EmptyView() }
                .overlay {
                    ContentUnavailableView {
                        Label("Empty", systemImage: "checklist")
                    } description: {
                        Text("Add an item.")
                    } actions: {
                        Button("Create") { taps += 1 }
                    }
                }
                .navigationTitle("Items")
        }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0), keyboard: EdgeInsets())
        host.flush()
        let title = try #require(host.view(withText: "Empty"))
        let detail = try #require(host.view(withText: "Add an item."))
        let action = try #require(host.view(withText: "Create"))
        for text in [title, detail, action] {
            #expect(abs(text.absoluteFrame.midX - 201) <= 1)
        }
        #expect(title.absoluteFrame.maxY <= detail.absoluteFrame.minY)
        #expect(detail.absoluteFrame.maxY < action.absoluteFrame.minY)
        // Midpoint between the large bar at 168 and the bottom inset at 840.
        #expect(abs(detail.absoluteFrame.midY - 504) < 40)
        host.tap("Create")
        #expect(taps == 1)
    }

    @Test func labelAloneStaysCenteredOnResize() throws {
        let host = TestHost(ContentUnavailableView { Text("No entries") }
            .environment(\.layoutDirection, .rightToLeft)
            .dynamicTypeSize(.accessibility1), interfaceFamily: .phone)
        host.resize(to: CGSize(width: 600, height: 300))
        let frame = try #require(host.view(withText: "No entries")).absoluteFrame
        #expect(abs(frame.midX - 300) <= 1)
        #expect(abs(frame.midY - 150) <= 1)
        #expect(frame.height > 24)
    }
}
