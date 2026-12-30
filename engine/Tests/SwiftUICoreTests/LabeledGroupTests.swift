import Foundation
import SwiftUIHeadless
import Testing

@MainActor
struct LabeledGroupTests {
    @Test func labeledControlsUseTheirTitleAndForwardSelectionToTheMenu() throws {
        var picks = [String]()
        let controls: ControlGroup<LabeledControlGroupContent<Button<Text>, Text>> = ControlGroup("Actions") {
            Button("Make a copy") { picks.append("Copy") }
        }
        let host = TestHost(controls.controlGroupStyle(.menu), interfaceFamily: .phone)
        try #require(host.texts.contains("Actions"))
        host.tap("Actions")
        host.finishAnimations()
        try #require(host.texts.contains("Make a copy"))
        host.tap("Make a copy")
        host.finishAnimations()
        #expect(picks == ["Copy"])
        #expect(!host.texts.contains("Make a copy"))
    }

    @Test func aToolbarGroupCollapsesAtNarrowWidthsAndExpandsAgain() throws {
        var selected = 0
        let actions = ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Keep original") { selected = 1 }
            Button("Save duplicate") { selected = 2 }
        } label: {
            Text("Actions")
        }
        let host = TestHost(NavigationStack {
            Text("File").toolbar { actions }
        }, size: CGSize(width: 640, height: 500), interfaceFamily: .phone)
        try #require(host.texts.contains("Save duplicate"))
        #expect(!host.texts.contains("Actions"))
        host.tap("Keep original")
        #expect(selected == 1)
        host.resize(to: CGSize(width: 170, height: 500))
        try #require(host.texts.contains("Actions"))
        #expect(!host.texts.contains("Keep original"))
        host.tap("Actions")
        host.finishAnimations()
        try #require(host.texts.contains("Save duplicate"))
        host.tap("Save duplicate")
        host.finishAnimations()
        #expect(selected == 2)
        host.resize(to: CGSize(width: 640, height: 500))
        #expect(!host.texts.contains("Actions"))
        #expect(host.texts.contains("Keep original"))
    }

    @Test func localizedDynamicAndSpecializedGroupLabels() {
        let title = String("Choices")
        let first = ControlGroup(title) { Text("A") }
        let second = ControlGroup(title, systemImage: "plus") { Text("B") }
        let third: ControlGroup<Text> = ControlGroup { Text("C") } label: { Text("Pick") }
        let action: ToolbarItemGroup<LabeledToolbarItemGroupContent<Text, Text>> = ToolbarItemGroup {
            Text("D")
        } label: { Text("Actions") }
        let host = TestHost(VStack {
            first
            second
            third
            ControlGroup("Extra", image: "asset") { Text("E") }
        })
        #expect(host.texts == ["A", "B", "C", "E"])
        let toolbar = TestHost(NavigationStack {
            Text("Page").toolbar { action }
        }, interfaceFamily: .phone)
        #expect(toolbar.texts.contains("D"))
    }

    @Test func titleResourcesAndExplicitContentTypesKeepTheLabel() {
        let title: LocalizedStringResource = "Filters"
        let typed: ControlGroup<LabeledControlGroupContent<Text, Label<Text, Image>>> =
            ControlGroup(title, systemImage: "plus") { Text("Insert") }
        let legacy: ControlGroup<Text> = ControlGroup("File") { Text("New") }
        let third = ControlGroup(title) { Text("Clear") }
        let host = TestHost(VStack {
            typed
            legacy
            third
        }.controlGroupStyle(.menu), interfaceFamily: .phone)
        #expect(host.texts.filter { $0 == "Filters" }.count == 2)
        #expect(host.texts.contains("File"))
        #expect(!host.texts.contains("Insert"))
    }

    @Test func namedGroupTransformsUseLiveSubviewAndSectionCollections() {
        let leaves: Group<GroupElementsOfContent<Text, Text>> = Group(subviews: Text("Leaf")) { views in
            Text("Leaves \(views.count)")
        }
        let sections: Group<GroupSectionsOfContent<Text, Text>> = Group(sections: Text("One")) { views in
            Text("Sections \(views.count)")
        }
        let host = TestHost(VStack {
            leaves
            sections
        })
        #expect(host.texts == ["Leaves 1", "Sections 1"])
    }
}
