import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneScrollBackgroundTests {
    private func page<V: View>(_ content: V, top: CGFloat = 0) -> TestHost {
        TestHost(size: CGSize(width: 390, height: 800), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: NavigationStack { content }, backend: backend)
            graph.setSafeAreaInsets(container: EdgeInsets(top: top, bottom: 34), keyboard: EdgeInsets())
            return graph
        }
    }

    private var rows: some View {
        VStack { Text("North") }
            .frame(maxWidth: .infinity, minHeight: 1200, alignment: .top)
    }

    // These pages use rectangular fills only. Read the frontmost non-clear
    // one, so an opaque title panel obscuring a correct page fill fails.
    private func fill(_ host: TestHost, at y: CGFloat) -> Color.Resolved? {
        for view in host.allViews.reversed() where view.absoluteFrame.contains(CGPoint(x: 195, y: y)) {
            if case .shape(let shape) = view.content, let color = shape.fill, color.opacity > 0 {
                return color
            }
        }
        return nil
    }

    @Test(arguments: [CGFloat(0), 54])
    func fullPageColorShowsBehindBothRowsAtTheLargeTitleEdge(top: CGFloat) throws {
        let host = page(ScrollView { rows }
            .background(Color.blue)
            .navigationTitle("Gallery")
            .safeAreaInset(edge: .bottom) { Color.yellow.frame(height: 32) }, top: top)
        let title = try #require(host.view(withText: "Gallery")).absoluteFrame
        let row = try #require(host.view(withText: "North")).absoluteFrame
        let blue = Color.blue.resolve(in: EnvironmentValues())
        let opaqueBar = _PhoneNavigationLevel.systemBackground.resolve(in: EnvironmentValues())
        #expect(row.minY > title.maxY)
        #expect(fill(host, at: top + 22) == blue)
        #expect(fill(host, at: title.midY) == blue)
        #expect(fill(host, at: row.midY) == blue)
        host.scroll(to: CGPoint(x: 0, y: 12))
        #expect(fill(host, at: title.midY - 12) == opaqueBar)
        host.scroll(to: CGPoint(x: 0, y: 80))
        #expect(fill(host, at: top + 22) == opaqueBar)
        host.scroll(to: .zero)
        #expect(fill(host, at: title.midY) == blue)
        #expect(host.view(withText: "North")?.absoluteFrame == row)
        #expect(!host.graph.needsUpdate)
    }

    @Test func insetNestedAndInlineColorsLeaveTheBarAlone() throws {
        let inset = page(ScrollView { rows }
            .background(Color.blue, ignoresSafeAreaEdges: [])
            .navigationTitle("Gallery"))
        let nested = page(ScrollView {
            ScrollView { rows }.background(Color.blue).frame(height: 320)
        }.navigationTitle("Gallery"))
        let partial = page(VStack {
            ScrollView { rows }.background(Color.blue).frame(height: 320)
            Spacer()
        }.navigationTitle("Gallery"))
        let inline = page(ScrollView { rows }
            .background(Color.blue)
            .navigationTitle("Gallery")
            .navigationBarTitleDisplayMode(.inline))
        for host in [inset, nested, partial, inline] {
            let title = try #require(host.view(withText: "Gallery")).absoluteFrame
            #expect(fill(host, at: title.midY) == _PhoneNavigationLevel.systemBackground.resolve(in: EnvironmentValues()))
        }
    }
}
