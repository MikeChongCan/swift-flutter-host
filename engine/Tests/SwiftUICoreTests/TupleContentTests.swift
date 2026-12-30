import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@Suite(.serialized) @MainActor
struct TupleContentTests {
    @Test func siblingsOccupySeparateRowsAndKeepTheirState() throws {
        struct Counter: View {
            let name: String
            @State var count = 0
            var body: some View {
                Button("\(name) \(count)") { count += 1 }
            }
        }
        let host = TestHost(VStack {
            TupleContent((Counter(name: "Oak"), Counter(name: "Elm")))
            TupleContent(Text("Pine"))
        })
        let oak = try #require(host.view(withText: "Oak 0"))
        let elm = try #require(host.view(withText: "Elm 0"))
        let pine = try #require(host.view(withText: "Pine"))
        #expect(oak.absoluteFrame.maxY <= elm.absoluteFrame.minY)
        #expect(elm.absoluteFrame.maxY <= pine.absoluteFrame.minY)
        host.tap("Elm 0")
        host.tap("Oak 0")
        host.tap("Elm 1")
        #expect(host.texts == ["Oak 1", "Elm 2", "Pine"])
    }

    @Test func toolbarCommandsAndMenuPreserveSiblingOrder() throws {
        let tools = TupleContent((
            ToolbarItem(placement: .topBarLeading) { Text("Oak") },
            ToolbarItem(placement: .topBarTrailing) { Text("Elm") }
        ))
        var items: [(ToolbarItemPlacement, any View)] = []
        tools._toolbarItems(into: &items)
        #expect(items.map(\.0) == [.topBarLeading, .topBarTrailing])
        let commands = TupleContent((
            CommandMenu("First") { Button("One") {} },
            CommandMenu("Second") { Button("Two") {} }
        ))
        var entries: [CommandEntry] = []
        commands._commandEntries(into: &entries)
        let titles = entries.compactMap { entry -> String? in
            guard case let .menu(title, _) = entry else { return nil }
            return title
        }
        #expect(titles == ["First", "Second"])
        let host = TestHost(Menu("Actions") {
            TupleContent((Button("One") {}, Button("Two") {}))
        }, interfaceFamily: .phone)
        host.tap("Actions")
        host.finishAnimations()
        #expect(host.texts.filter { $0 != "Actions" } == ["One", "Two"])
    }
}
