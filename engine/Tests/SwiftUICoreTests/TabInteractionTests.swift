import Foundation
import SwiftUIHeadless
import Testing
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor
struct TabInteractionTests {
    @Test func decorationsTargetTheTabButtonAndPreserveSelection() {
        let host = TestHost(TabView {
            Tab("First", systemImage: "star") { Text("One") }
            Tab("Second", image: "folder") { Text("Two") }
                .accessibilityIdentifier("folder-tab")
                .accessibilityLabel("Folder")
                .accessibilityLabel("Ignored", isEnabled: false)
                .accessibilityValue(Text("3"))
                .accessibilityHint("Open folder")
                .accessibilityInputLabels(["Files"])
                .help("Browse")
        }, interfaceFamily: .phone)
        let attributes = host.allViews.compactMap(\.accessibility)
        #expect(attributes.contains { $0.identifier == "folder-tab" })
        #expect(attributes.contains { $0.label == "Folder" })
        #expect(!attributes.contains { $0.label == "Ignored" })
        #expect(attributes.contains { $0.value == "3" })
        #expect(attributes.contains { $0.hint == "Open folder" })
        #expect(attributes.contains { $0.inputLabels == ["Files"] })
        #expect(attributes.contains { $0.help == "Browse" })
        host.tap("Second")
        #expect(host.texts.contains("Two"))
    }

    @Test func dragTransfersThePayloadToAnotherTab() throws {
        var received: [String] = []
        let host = TestHost(TabView {
            Tab { Text("One") } label: { Text("From") }.draggable("Card")
            Tab { Text("Two") } label: { Text("To") }
                .dropDestination(for: String.self) { received = $0 }
                .springLoadingBehavior(.disabled)
        }, interfaceFamily: .phone)
        let source = try #require(host.allViews.first { $0.node?.actions.dragItem != nil }?.node)
        let target = try #require(host.allViews.first { $0.node?.actions.drop != nil }?.node)
        let drag = try #require(DragInteraction(source: source, location: .zero))
        #expect(drag.hover(target, at: .zero))
        #expect(drag.drop(target, at: .zero))
        #expect(received == ["Card"])
    }

    @Test func sidebarActionsAndDefaultLabels() {
        var actions = 0
        let host = TestHost(TabView {
            TabSection("Group") {
                Tab("A", systemImage: "star") { Text("One") }
            }.sectionActions { Button("Add") { actions += 1 } }
        }.tabViewStyle(.sidebarAdaptable).defaultTabBarPlacement(.sidebar), interfaceFamily: .phone)
        host.tap("Add")
        #expect(actions == 1)
        #expect(Tab { Text("Page") }.role == nil)
        #expect(Tab(value: 1) { Text("Page") }.value == 1)
        #expect(Tab(value: 2) { Text("Page") } label: { Text("Name") }.label.plainString == "Name")
        #expect(Tab("A", image: "star", value: 3) { Text("Page") }.label.icon.source == .named("star"))
        #expect(Tab("A", systemImage: "star", value: 4) { Text("Page") }.label.icon.source == .system("star"))
    }

    @Test func popoversAreAnchoredToTheButton() {
        struct Item: Identifiable { var id: String }
        let host = TestHost(TabView {
            Tab("Help", systemImage: "questionmark") { Text("Page") }
                .popover(isPresented: .constant(true)) { Text("Details") }
        })
        #expect(host.texts.contains("Details"))
        let other = TestHost(TabView {
            Tab("Help", systemImage: "questionmark") { Text("Page") }
                .popover(item: .constant(Item(id: "More"))) { Text($0.id) }
        })
        #expect(other.texts.contains("More"))
    }
}
