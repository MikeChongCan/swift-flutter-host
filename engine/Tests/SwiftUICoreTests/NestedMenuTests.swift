import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct NestedMenuTests {
    @MainActor private final class Choices {
        var picked = [String]()
        let options = ["Blue", "Orange"]
    }

    private struct Submenu: View {
        let choices: Choices

        var body: some View {
            Menu("Color") {
                ForEach(choices.options, id: \.self) { color in
                    Button(color) { choices.picked.append(color) }
                }
            }
        }
    }

    private func tap(_ title: String, on host: TestHost) throws {
        try #require(host.texts.contains(title))
        host.tap(title)
        host.finishAnimations()
    }

    @Test func aContextMenuKeepsTheSubmenuPresenterAlive() throws {
        let choices = Choices()
        let host = TestHost(Text("Sample").contextMenu {
            Button("Reset") { choices.picked = [] }
            Submenu(choices: choices)
        }, interfaceFamily: .phone)
        try #require(host.texts.contains("Sample"))
        host.secondaryClick("Sample")
        host.finishAnimations()
        try tap("Color", on: host)
        #expect(host.graph.presentations.entries.value.count == 2)
        try tap("Blue", on: host)
        #expect(choices.picked == ["Blue"])
        #expect(host.graph.presentations.entries.value.isEmpty)
    }

    @Test func backClosesOnlyTheSubmenuAndSelectionClosesBoth() throws {
        let choices = Choices()
        let host = TestHost(Menu("Options") { Submenu(choices: choices) }, interfaceFamily: .phone)
        try tap("Options", on: host)
        try tap("Color", on: host)
        try #require(host.texts.contains("Orange"))
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(choices.picked.isEmpty)
        #expect(host.graph.presentations.entries.value.count == 1)
        #expect(!host.texts.contains("Orange"))
        try tap("Color", on: host)
        try tap("Orange", on: host)
        #expect(choices.picked == ["Orange"])
        #expect(host.graph.presentations.entries.value.isEmpty)
    }

    @Test func toolbarMenuShowsLabeledOptions() throws {
        let choices = Choices()
        let host = TestHost(NavigationStack {
            Text("Page").toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Options") {
                        Button("Apply", systemImage: "checkmark") { choices.picked.append("Apply") }
                        Button("Skip", systemImage: "xmark") {}.labelStyle(.iconOnly)
                    }
                }
            }
        }, interfaceFamily: .phone)
        try tap("Options", on: host)
        #expect(!host.texts.contains("Skip"))
        try tap("Apply", on: host)
        #expect(choices.picked == ["Apply"])
        #expect(host.graph.presentations.entries.value.isEmpty)
    }
}
