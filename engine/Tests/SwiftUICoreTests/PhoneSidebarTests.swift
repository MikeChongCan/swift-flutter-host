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
        let header = try #require(host.allViews.first { $0.accessibility?.traits.contains(.isHeader) == true &&
            $0.allDescendants.contains { $0.text == "Folders" } })
        #expect(header.node?.actions.primary != nil)
        header.node?.actions.primary?()
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Archive"))
    }

    @Test(arguments: [CGFloat(12), 68])
    func sectionButtonOwnsThePaddedHeadingAndKeepsInnerActions(minimum: CGFloat) throws {
        struct Library: View {
            @State var open = true
            @State var pinned = false
            var body: some View {
                List {
                    Section(isExpanded: $open) {
                        Text("Drawing")
                    } header: {
                        HStack {
                            Text("Sketches")
                            Button(pinned ? "Unpin" : "Pin") { pinned.toggle() }
                        }
                    }
                    Section("Other") { Text("Study") }
                }.listStyle(.sidebar)
            }
        }
        let host = TestHost(Library().environment(\.defaultMinListHeaderHeight, minimum),
                            size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        let header = try #require(host.allViews.first { $0.node?.actions.primary != nil &&
            $0.allDescendants.contains { $0.text == "Sketches" } })
        #expect(header.absoluteFrame.minX == 16 && header.absoluteFrame.maxX == 386)
        #expect(header.absoluteFrame.height >= max(44, minimum))
        #expect(header.accessibility?.traits.contains([.isHeader, .isButton]) == true)
        #expect(header.accessibility?.children == .combine)
        #expect(header.allDescendants.filter { $0.node?.actions.primary != nil }.count == 1)
        #expect(host.allViews.allSatisfy { $0.node?.actions.primary == nil || !$0.allDescendants.contains { $0.text == "Other" } })
        host.tap("Pin")
        host.finishAnimations()
        #expect(host.texts.contains("Unpin") && host.texts.contains("Drawing"))
        host.tap("Sketches")
        host.finishAnimations()
        #expect(host.texts.contains("Unpin") && !host.texts.contains("Drawing"))
        host.tap("Sketches")
        host.finishAnimations()
        #expect(host.texts.contains("Drawing"))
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

    @Test func clearRowsExposeCardEdgesWithoutChangingTheRowPositions() throws {
        struct Gallery: View {
            @State private var separate = true

            var body: some View {
                List {
                    Text("Location").listRowBackground(separate ? Color.clear : Color.green)
                    Button("Photograph") { separate.toggle() }
                    Text("Credit").listRowBackground(separate ? Color.clear : nil)
                }
                .listStyle(.sidebar)
            }
        }
        let host = TestHost(Gallery(), size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        let original = try #require(host.view(withText: "Photograph")).absoluteFrame
        for (step, radius) in [CGFloat(26), 0, 26].enumerated() {
            if step > 0 {
                host.tap("Photograph")
                host.flush()
                host.finishAnimations()
            }
            let row = try #require(host.allViews.first { view in
                guard case .effect(.clip) = view.content, view.frame.width == 358 else { return false }
                return view.allDescendants.contains { $0.text == "Photograph" }
            })
            #expect(row.absoluteFrame.minX == 16)
            #expect(host.view(withText: "Photograph")?.absoluteFrame == original)
            let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius,
                                               bottomTrailingRadius: radius, topTrailingRadius: radius)
            #expect(row.content == .effect(.clip(shape.path(in: CGRect(origin: .zero, size: row.frame.size)))))
            let lines = host.allViews.filter { view in
                if case .color = view.content { return view.frame.height > 0 && view.frame.height <= 1 }
                return false
            }
            #expect(lines.count == (radius == 0 ? 2 : 0))
        }
    }

    @Test func clearRowsRespectExplicitDividersAndPlainListSeparators() {
        let rows = List {
            Text("Spring").listRowBackground(Color.clear).listRowSeparator(.visible, edges: .bottom)
            Text("Summer")
            Text("Autumn").listRowBackground(Color.clear)
        }
        for grouped in [true, false] {
            let host = grouped ? TestHost(rows.listStyle(.insetGrouped), interfaceFamily: .phone)
                               : TestHost(rows.listStyle(.plain), interfaceFamily: .phone)
            let lines = host.allViews.filter { view in
                if case .color = view.content { return view.frame.height > 0 && view.frame.height <= 1 }
                return false
            }
            #expect(lines.count == (grouped ? 1 : 2))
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

    @Test func sectionLeadingMarginReplacesTheSidebarInset() throws {
        let host = TestHost(List {
            Section("First") { Text("Leaf") }.listSectionMargins(.leading, 42)
            Section("Second") { Text("Flower") }
        }.listStyle(.sidebar), size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        for label in ["First", "Leaf"] {
            let text = try #require(host.view(withText: label))
            #expect(text.absoluteFrame.minX == 62) // Requested margin plus 20 points of cell padding.
        }
        let standard = try #require(host.view(withText: "Flower"))
        #expect(standard.absoluteFrame.minX == 36)
    }

    @Test func cardEdgesDoNotBuildNeighboursOutsideTheLazyWindow() {
        final class Tracker {
            var built = Set<Int>()
            var mounted = Set<Int>()
        }
        struct Probe: View {
            let tracker: Tracker
            let index: Int

            static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
                let item = view.value
                item.tracker.built.insert(item.index)
                return .unaryElement(view: view, inputs: inputs)
            }

            var body: some View {
                let _ = tracker.mounted.insert(index)
                Text("Item \(index)")
            }
        }
        let tracker = Tracker()
        let host = TestHost(List {
            Section {
                ForEach(0..<500, id: \.self) { Probe(tracker: tracker, index: $0) }
            }
            Text("End")
        }.listStyle(.sidebar), size: CGSize(width: 390, height: 320), interfaceFamily: .phone)
        #expect(host.texts.contains("Item 0"))
        #expect(tracker.built == tracker.mounted)
        host.scroll(to: CGPoint(x: 0, y: 5_000))
        #expect(!host.texts.contains("Item 0"))
        #expect(tracker.built == tracker.mounted)
    }

    @Test(arguments: [CGFloat(104), 330])
    func insertingTallRowsAtTheTopKeepsTheLargeTitleVisible(height: CGFloat) throws {
        struct Gallery: View {
            let height: CGFloat
            @State private var loaded = false

            var body: some View {
                NavigationStack {
                    List {
                        if loaded {
                            Section { Text("Cover").frame(height: height) }
                        }
                        Button("Show cover") { loaded = true }
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("Gallery")
                    .navigationBarTitleDisplayMode(.large)
                }
            }
        }
        let host = TestHost(Gallery(height: height), size: CGSize(width: 390, height: 440), interfaceFamily: .phone)
        try #require(host.view(withText: "Show cover") != nil)
        host.tap("Show cover")
        host.flush()
        host.finishAnimations()
        let scroll = try #require(host.allViews.first { view in
            if case .scrollView = view.content { return true }
            return false
        })
        let title = try #require(host.view(withText: "Gallery"))
        #expect(host.texts.contains("Cover"))
        #expect(scroll.contentOffset.y == 0)
        #expect(title.absoluteFrame.minY == 58)
        #expect(title.accessibility?.isHidden == false)
    }

    @Test(arguments: [CGFloat(0), 24, 48])
    func firstCardAfterLoadingStartsUnderTheLargeTitle(top: CGFloat) throws {
        struct Gallery: View {
            @State private var albums: [String] = []
            @State private var heading: String?

            var body: some View {
                NavigationStack {
                    List {
                        if albums.isEmpty {
                            Button("Load") { albums = ["Mountains"] }
                        } else {
                            ForEach(albums, id: \.self) { album in
                                Section {
                                    ForEach([album], id: \.self) { Text($0) }
                                } header: {
                                    if let heading { Text(heading) }
                                }
                            }
                        }
                        Color.clear.frame(height: 40).listRowBackground(Color.clear)
                    }
                    .listStyle(.sidebar)
                    .navigationTitle("Library")
                    .navigationBarTitleDisplayMode(.large)
                }
            }
        }
        let host = TestHost(size: CGSize(width: 390, height: 800), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: Gallery(), backend: backend)
            graph.setSafeAreaInsets(container: EdgeInsets(top: top, bottom: 24), keyboard: EdgeInsets())
            return graph
        }
        try #require(host.view(withText: "Load") != nil)
        host.tap("Load")
        host.flush()
        host.finishAnimations()
        let title = try #require(host.view(withText: "Library"))
        let card = try #require(host.allViews.first { view in
            guard case .effect(.clip) = view.content, view.frame.width == 358 else { return false }
            return view.allDescendants.contains { $0.text == "Mountains" }
        })
        // The 44 point toolbar and 62 point title consume the entire top inset.
        // An empty optional heading adds neither a header nor an inter-section gap.
        #expect(title.absoluteFrame.minY == top + 58)
        #expect(card.absoluteFrame.minY == top + 106)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26,
                                           bottomTrailingRadius: 26, topTrailingRadius: 26)
        #expect(card.content == .effect(.clip(shape.path(in: CGRect(origin: .zero, size: card.frame.size)))))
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
