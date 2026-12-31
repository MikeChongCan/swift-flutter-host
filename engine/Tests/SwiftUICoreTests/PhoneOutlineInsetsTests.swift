import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneOutlineInsetsTests {
    private struct Catalog: View {
        let select: (String) -> Void
        @State private var shown = false
        @State private var places = false
        @State private var cities = false

        var body: some View {
            List {
                Section("Library") {
                    Button { select("Albums") } label: { Label("Albums", systemImage: "photo") }
                    Button("Toggle hierarchy") { shown.toggle() }
                }
                Section("Browse") {
                    Text("Recent")
                    if shown {
                        DisclosureGroup("Places", isExpanded: $places) {
                            DisclosureGroup("Cities", isExpanded: $cities) {
                                Button("Rome") { select("Rome") }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: [false, true], [false, true])
    func onlyOutlineRowsReserveDisclosureSpace(plain: Bool, rtl: Bool) throws {
        var selections: [String] = []
        let page = Catalog(select: { selections.append($0) })
        let list = plain ? AnyView(page.listStyle(.plain)) : AnyView(page.listStyle(.insetGrouped))
        let host = TestHost(list.environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight),
                            size: CGSize(width: 375, height: 812), interfaceFamily: .phone)
        func leading(_ frame: CGRect) -> CGFloat { rtl ? 375 - frame.maxX : frame.minX }
        func text(_ name: String) throws -> CGRect {
            try #require(host.view(withText: name)).absoluteFrame
        }
        func positions() throws -> [CGFloat] {
            let icon = try #require(host.allViews.first {
                if case .image(let image) = $0.content { return image.source == .system("photo") }
                return false
            })
            return try [leading(icon.absoluteFrame), leading(text("Albums")),
                        leading(text("Toggle hierarchy")), leading(text("Recent"))]
        }
        let initial = try positions()
        func toggle(_ action: String, beside title: String) throws {
            let row = try text(title)
            let button = try #require(host.allViews.first {
                $0.accessibility?.label == action && $0.node?.actions.primary != nil &&
                    (row.minY...row.maxY).contains($0.absoluteFrame.midY)
            })
            button.node?.actions.primary?()
            host.flush()
            host.finishAnimations()
            #expect(try positions() == initial)
        }

        host.tap("Toggle hierarchy")
        host.finishAnimations()
        #expect(try positions() == initial)
        let header = try leading(text("Places"))
        // The phone chevron trails the label. Root labels start at the
        // ordinary inset and each level adds 20 pt in both list styles.
        #expect(header == initial[3])
        #expect(header == (plain ? 16 : 36))
        #expect(!host.texts.contains("Cities"))
        try toggle("Expand", beside: "Places")
        #expect(try leading(text("Cities")) == header + 20)
        try toggle("Expand", beside: "Cities")
        // Compare button labels with the same intrinsic padding at both depths.
        let topButton = try leading(text("Toggle hierarchy"))
        #expect(try leading(text("Rome")) == topButton + 2 * 20)
        host.tap("Rome")
        host.tap("Albums")
        #expect(selections == ["Rome", "Albums"])
        try toggle("Collapse", beside: "Cities")
        #expect(!host.texts.contains("Rome"))
        try toggle("Collapse", beside: "Places")
        #expect(!host.texts.contains("Cities"))
        host.tap("Toggle hierarchy")
        host.finishAnimations()
        #expect(!host.texts.contains("Places"))
        #expect(try positions() == initial)
        #expect(host.backend.unsupported.isEmpty)
    }
}
