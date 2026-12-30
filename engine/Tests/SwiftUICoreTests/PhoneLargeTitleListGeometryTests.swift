import Foundation
import SwiftUIHeadless
import Testing

@MainActor
struct PhoneLargeTitleListGeometryTests {
    enum HeaderBuilder: CaseIterable, Sendable {
        case optional, conditional, group, erased
    }

    private struct Page: View {
        let builder: HeaderBuilder
        @State private var showsHeader = false

        var body: some View {
            NavigationStack {
                List {
                    switch builder {
                    case .optional:
                        Section { Text("Maple") } header: {
                            if showsHeader { Text("Trees") }
                        }
                    case .conditional:
                        Section { Text("Maple") } header: {
                            if showsHeader { Text("Trees") } else { EmptyView() }
                        }
                    case .group:
                        Section { Text("Maple") } header: {
                            Group { if showsHeader { Text("Trees") } }
                        }
                    case .erased:
                        Section { Text("Maple") } header: {
                            showsHeader ? AnyView(Text("Trees")) : AnyView(EmptyView())
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle("Library")
                .navigationBarTitleDisplayMode(.large)
                .toolbar { Button("Header") { showsHeader.toggle() } }
            }
        }
    }

    @Test(arguments: HeaderBuilder.allCases)
    func anEmptyFirstHeaderLeavesNoSpaceUnderTheLargeTitle(builder: HeaderBuilder) throws {
        let host = TestHost(size: CGSize(width: 402, height: 874), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: Page(builder: builder).environment(\.displayScale, 3), backend: backend)
            graph.setSafeAreaInsets(container: EdgeInsets(top: 62, bottom: 34), keyboard: EdgeInsets())
            return graph
        }

        let title = try #require(host.view(withText: "Library")).absoluteFrame
        let rowLabel = try #require(host.view(withText: "Maple"))
        let initial = try #require(firstCard(in: host))
        // SwiftUI on an iPhone 17 at 3× places the title at 119⅔ and the
        // first card at 168. Allow for whole-point headless font metrics.
        #expect(abs(title.minY - (120 - 1.0 / 3)) < 0.34)
        #expect(initial == CGRect(x: 16, y: 168, width: 370, height: 52))
        #expect(initial.minY - title.maxY <= 8)

        host.tap("Header")
        let titled = try #require(firstCard(in: host))
        #expect(abs(titled.minY - initial.minY - (40 + 1.0 / 3)) < 0.001)
        #expect(host.texts.contains("Trees"))

        host.tap("Header")
        let restored = try #require(firstCard(in: host))
        #expect(restored == initial)
        let keepsRow = host.view(withText: "Maple") === rowLabel
        #expect(keepsRow)
    }

    private func firstCard(in host: TestHost) -> CGRect? {
        host.allViews.first {
            guard case .effect(.clip) = $0.content, $0.frame.width == 370 else { return false }
            return $0.allDescendants.contains { $0.text == "Maple" }
        }?.absoluteFrame
    }
}
