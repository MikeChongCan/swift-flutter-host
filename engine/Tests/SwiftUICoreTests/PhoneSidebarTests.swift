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
        #expect(first.minX == 36)
        #expect(second.midY - first.midY >= 44)
        let lines = host.allViews.compactMap { view -> CGRect? in
            guard case .color = view.content, view.frame.height > 0, view.frame.height <= 1 else { return nil }
            return view.absoluteFrame
        }
        try #require(lines.count == 1)
        #expect(lines[0].minX == first.minX && lines[0].maxX == 354)
        #expect(lines[0].minY > first.maxY && lines[0].maxY < second.minY)
        #expect(!host.texts.contains("Archive"))
        let expand = try #require(host.allViews.first { $0.accessibility?.label == "Expand" })
        expand.node?.actions.primary?()
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Archive"))
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func expandableHeadersUseThePrimaryLabelOnTheMobilePage(scheme: ColorScheme) throws {
        let host = TestHost(List {
            Section("Archive", isExpanded: .constant(false)) { Text("Autumn") }
            Section("Recent") { Text("Spring") }
        }.listStyle(.sidebar)
            .environment(\.labelColors, .iOS)
            .environment(\.colorScheme, scheme),
            size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        for (name, level) in [("Archive", 0), ("Recent", 1)] {
            let view = try #require(host.view(withText: name))
            guard case .text(let text) = view.content else { Issue.record("Missing heading"); return }
            #expect(text.color == LabelColors.iOS.color(level, in: scheme))
        }
    }

    @Test func sidebarSectionsUseRoundedCardsAndRespectRowBackgrounds() throws {
        let host = TestHost(List(selection: Binding<String?>.constant("Lake")) {
            Section {
                ForEach(["Hills", "Valley"], id: \.self) { name in
                    Text(name).listRowBackground(name == "Valley" ? Color.green : nil)
                }
            }
            Section { Text("Trail").listRowBackground(Color.clear) }
            Section { Text("Lake").tag("Lake").listRowBackground(Color.green) }
        }.listStyle(.sidebar), size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        let rows = host.allViews.filter { view in
            if case .effect(.clip) = view.content { return view.frame.height >= 44 && view.frame.width == 358 }
            return false
        }
        try #require(rows.count == 4)
        let expected: [Color] = [.white, .green, .clear, .listSelection]
        for (index, row) in rows.enumerated() {
            #expect(row.absoluteFrame.minX == 16)
            let top: CGFloat = index == 1 ? 0 : 26
            let bottom: CGFloat = index == 0 ? 0 : 26
            let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                               bottomTrailingRadius: bottom, topTrailingRadius: top)
            #expect(row.content == .effect(.clip(shape.path(in: CGRect(origin: .zero, size: row.frame.size)))))
            let fill = try #require(row.allDescendants.compactMap { view -> Color.Resolved? in
                guard view.frame.size == row.frame.size, case .color(let color) = view.content else { return nil }
                return color
            }.first)
            #expect(fill == expected[index].resolve(in: EnvironmentValues()))
        }
    }

    @Test func standaloneRowAfterSectionKeepsTheSectionBottomCorners() throws {
        let host = TestHost(List {
            Section {
                ForEach(["Cedar"], id: \.self) { name in Text(name) }
            }
            Color.clear.frame(height: 40).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }.listStyle(.sidebar), size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        let row = try #require(host.allViews.first { view in
            guard case .effect(.clip) = view.content, view.frame.width == 358 else { return false }
            return view.allDescendants.contains { $0.text == "Cedar" }
        })
        let shape = UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26,
                                           bottomTrailingRadius: 26, topTrailingRadius: 26)
        #expect(row.content == .effect(.clip(shape.path(in: CGRect(origin: .zero, size: row.frame.size)))))
        #expect(!row.allDescendants.contains { view in
            if case .color = view.content { return view.frame.height > 0 && view.frame.height <= 1 }
            return false
        })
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
        // A titled group uses half the usual 35pt gap before its 40⅓pt header.
        #expect(abs(expanded.midY - second.midY - (40 + 1.0 / 3 - 35.0 / 2)) < 0.001)
        host.tap("Toggle")
        host.flush()
        #expect(!host.texts.contains("Recent"))
        #expect(host.view(withText: "Second")?.absoluteFrame == second)
    }
}
