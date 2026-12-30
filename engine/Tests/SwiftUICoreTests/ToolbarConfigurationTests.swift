import Foundation
import SwiftUIHeadless
import Testing

@MainActor
struct ToolbarConfigurationTests {
    @Observable final class SearchModel {
        var query = ""
        var presented = false
    }

    private struct SearchPage: View {
        @Bindable var model: SearchModel
        let toolbarInsideSearch: Bool

        var body: some View {
            NavigationStack {
                let rows = List { Text(model.query.isEmpty ? "Library" : "Found \(model.query)") }
                if toolbarInsideSearch {
                    rows.toolbar { actions }
                        .searchable(text: $model.query, isPresented: $model.presented, prompt: "Filter")
                } else {
                    rows.searchable(text: $model.query, isPresented: $model.presented, prompt: "Filter")
                        .toolbar { actions }
                }
            }
        }

        @ToolbarContentBuilder private var actions: some ToolbarContent {
            ToolbarItem(placement: .bottomBar) { Button("Sort", systemImage: "arrow.up.arrow.down") {} }
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { Button("New", systemImage: "plus") {} }
        }
    }

    @Test(arguments: [false, true])
    func bottomSearchUsesItsRequestedSlotAndKeepsTheFocusedEditor(toolbarInsideSearch: Bool) throws {
        let model = SearchModel()
        let host = TestHost(SearchPage(model: model, toolbarInsideSearch: toolbarInsideSearch),
                            size: CGSize(width: 480, height: 784), interfaceFamily: .phone)
        let fields = searchFields(in: host)
        #expect(fields.count == 1)
        let field = try #require(fields.first)
        let sort = try #require(action("Sort", in: host)).absoluteFrame
        let create = try #require(action("New", in: host)).absoluteFrame
        let input = field.absoluteFrame
        #expect(sort.midX < input.midX && input.midX < create.midX)
        #expect(abs(input.midY - sort.midY) < 2)

        field.node?.actions.focusChanged?(true)
        host.flush()
        #expect(model.presented)
        host.type("Oak")
        #expect(model.query == "Oak")
        let retained = searchFields(in: host)
        #expect(retained.count == 1)
        #expect(retained.first === field)
        #expect(host.texts.contains("Found Oak"))
    }

    @Test func principalSearchAndTrailingTitleReplaceTheirDefaultInstances() throws {
        let search = TestHost(NavigationStack {
            Text("Library content")
                .navigationTitle("Library")
                .searchable(text: .constant(""), prompt: "Filter")
                .toolbar { DefaultToolbarItem(kind: .search, placement: .principal) }
        }, interfaceFamily: .phone)
        let fields = searchFields(in: search)
        #expect(fields.count == 1)
        let field = try #require(fields.first).absoluteFrame
        #expect(field.midY < 100)

        let titled = TestHost(NavigationStack {
            Text("Library content")
                .navigationTitle("Library")
                .toolbar { DefaultToolbarItem(kind: .title, placement: .topBarTrailing) }
        }, interfaceFamily: .phone)
        let titles = titled.views(withText: "Library").map(\.absoluteFrame)
        #expect(titles.count == 1)
        let title = try #require(titles.first)
        #expect(title.midX > 300 && title.midY < 44)
    }

    @Test func aFlexibleGapUsesRoomBetweenToolbarActions() throws {
        func gap(_ sizing: SpacerSizing) throws -> CGFloat {
            let host = TestHost(NavigationStack {
                Text("Library content").toolbar {
                    ToolbarItem { Button("Sort", systemImage: "arrow.up.arrow.down") {} }
                    ToolbarSpacer(sizing)
                    ToolbarItem { Button("New", systemImage: "plus") {} }
                }
            }, size: CGSize(width: 480, height: 784), interfaceFamily: .phone)
            let sort = try #require(action("Sort", in: host)).absoluteFrame
            let create = try #require(action("New", in: host)).absoluteFrame
            return create.minX - sort.maxX
        }
        let fixed = try gap(.fixed)
        let flexible = try gap(.flexible)
        #expect(fixed > 8 && fixed < 40)
        #expect(flexible > 200)
    }

    @Test func phoneCustomizationDefaultsKeepAnAlwaysAvailableActionInMore() throws {
        var printed = false
        let host = TestHost(NavigationStack {
            Text("Library content").toolbar(id: "library") {
                ToolbarItem(id: "share") { Button("Share") {} }
                ToolbarItem(id: "archive") { Button("Archive") {} }.defaultCustomization(.hidden)
                ToolbarItem(id: "print") { Button("Print") { printed = true } }
                    .defaultCustomization(.hidden, options: .alwaysAvailable)
            }
        }, interfaceFamily: .phone)
        let content = host.texts
        #expect(content.contains("Share") && !content.contains("Archive") && !content.contains("Print"))
        let more = try #require(action("More", in: host))
        more.node?.actions.primary?()
        host.flush()
        let menu = host.texts
        try #require(menu.contains("Print"))
        #expect(!menu.contains("Archive"))
        host.tap("Print")
        #expect(printed)
        #expect(host.backend.unsupported.contains("toolbar customization editor"))
    }

    private func searchFields(in host: TestHost) -> [HeadlessView] {
        host.allViews.filter { if case .textField = $0.content { return true }; return false }
    }

    private func action(_ label: String, in host: TestHost) -> HeadlessView? {
        host.allViews.first { $0.accessibility?.label == label && $0.node?.actions.primary != nil }
    }
}
