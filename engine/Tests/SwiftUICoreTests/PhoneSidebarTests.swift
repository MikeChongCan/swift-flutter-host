import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneSidebarTests {
    private struct Page: View {
        @State private var expanded = false

        var body: some View {
            NavigationStack {
                List {
                    Text("Albums")
                    Text("Favorites")
                    Section("Folders", isExpanded: $expanded) { Text("Archive") }
                }
                .listStyle(.sidebar)
                .navigationTitle("Library")
            }
        }
    }

    @Test func sidebarAndTitleShareThePageColorAndKeepDisclosure() throws {
        let host = TestHost(Page(), size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Library")).absoluteFrame
        let ground = _PhoneNavigationLevel.pageBackground(
            grouped: true, sheet: false, custom: false
        ).resolve(in: EnvironmentValues())
        let panels = host.allViews.compactMap { view -> CGRect? in
            guard case .shape(let shape) = view.content, shape.fill == ground else { return nil }
            return view.absoluteFrame
        }
        // The large title has its own fill above the scrollable page.
        #expect(panels.contains { $0.height < 100 && $0.contains(CGPoint(x: title.midX, y: title.midY)) })
        #expect(panels.contains { $0.height > 400 && $0.width == 390 })
        let first = try #require(host.view(withText: "Albums")).absoluteFrame
        let second = try #require(host.view(withText: "Favorites")).absoluteFrame
        #expect(first.minX == 16)
        #expect(second.midY - first.midY >= 44)
        #expect(!host.allViews.contains { view in
            if case .color = view.content, view.frame.height > 0, view.frame.height <= 1 { return true }
            return false
        })
        #expect(!host.texts.contains("Archive"))
        let expand = try #require(host.allViews.first { $0.accessibility?.label == "Expand" })
        expand.node?.actions.primary?()
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Archive"))
    }

    @Test(arguments: [CGFloat(0), 24, 48])
    func bottomBarReservesClearanceAboveTheSystemArea(bottom: CGFloat) throws {
        let host = TestHost(size: CGSize(width: 390, height: 800), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: NavigationStack {
                VStack(spacing: 0) { Spacer(); Text("Last") }.toolbar {
                    ToolbarItem(placement: .bottomBar) { Button("Insert", systemImage: "plus") {} }
                }
            }, backend: backend)
            graph.setSafeAreaInsets(container: EdgeInsets(bottom: bottom), keyboard: EdgeInsets())
            return graph
        }
        let button = try #require(host.allViews.first { $0.accessibility?.label == "Insert" }).absoluteFrame
        #expect(button.height == 44)
        #expect(button.maxY == 800 - bottom - 10)
        #expect(host.view(withText: "Last")?.absoluteFrame.maxY == button.minY)
    }

    @Test func emptyConditionalHeaderTakesOnlyTheSectionGap() throws {
        struct Example: View {
            @State private var heading: String?
            var body: some View {
                List {
                    Section { Text("First") }
                    Section { Text("Second") } header: {
                        if let heading { Text(heading) }
                    }
                    Section { Text("Third") }
                    Button("Toggle") { heading = heading == nil ? "Recent" : nil }
                }
                .listStyle(.sidebar)
            }
        }
        let host = TestHost(Example(), size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        let first = try #require(host.view(withText: "First")).absoluteFrame
        let second = try #require(host.view(withText: "Second")).absoluteFrame
        let third = try #require(host.view(withText: "Third")).absoluteFrame
        #expect(second.midY - first.midY == third.midY - second.midY)
        host.tap("Toggle")
        host.flush()
        #expect(host.texts.contains("Recent"))
        let expanded = try #require(host.view(withText: "Second")).absoluteFrame
        #expect(expanded.midY - second.midY >= 40)
        host.tap("Toggle")
        host.flush()
        #expect(!host.texts.contains("Recent"))
        #expect(host.view(withText: "Second")?.absoluteFrame == second)
    }
}
