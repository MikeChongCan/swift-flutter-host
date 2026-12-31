import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct OutlineGroupTests {
    struct Folder {
        let key: Int
        var name: String
        var children: [Folder]?
    }

    struct Item: Identifiable {
        let id: Int
        var name: String
        var children: [Item]?
    }

    @Observable final class Tree {
        var folders = [
            Folder(key: 1, name: "First", children: [
                Folder(key: 11, name: "Branch", children: [Folder(key: 111, name: "Leaf")]),
                Folder(key: 12, name: "Sibling"),
            ]),
            Folder(key: 2, name: "Last", children: []),
        ]
        var items = [Item(id: 3, name: "Root", children: [Item(id: 4, name: "Child")])]
        var selection: Int?
        var multiple: Set<Int> = []
    }

    private func toggle(_ host: TestHost, _ label: String = "Expand", index: Int = 0) throws {
        let actions = host.allViews.filter { $0.accessibility?.label == label }.compactMap { $0.node?.actions.primary }
        try #require(actions.indices.contains(index))
        actions[index]()
        host.flush()
        host.finishAnimations()
    }

    @Test func singleRootExpandsOnDemandAndRendersActualChildren() throws {
        let tree = Tree()
        var visited: Set<Int> = []
        let outline: OutlineGroup<[Item], Int, Text, Text, DisclosureGroup<Text, OutlineSubgroupChildren>> =
            OutlineGroup(tree.items[0], children: \.children) { node in
                let _ = visited.insert(node.id)
                Text(node.name)
            }
        let host = TestHost(outline)
        #expect(visited == [3])
        #expect(host.texts == ["Root"])
        host.tap("Root")
        host.finishAnimations()
        #expect(visited == [3, 4])
        #expect(host.texts == ["Root", "Child"])
        host.tap("Root")
        host.finishAnimations()
        #expect(host.texts == ["Root"])
    }

    @Test func explicitIDsKeepNestedDisclosureStateWhenRootsMove() throws {
        struct Page: View {
            var tree: Tree
            var body: some View {
                List {
                    OutlineGroup(tree.folders, id: \.key, children: \.children) { item in Text(item.name) }
                }
            }
        }
        let tree = Tree()
        let host = TestHost(Page(tree: tree), size: CGSize(width: 380, height: 600), interfaceFamily: .phone)
        #expect(host.texts == ["First", "Last"])
        #expect(host.allViews.filter { $0.accessibility?.label == "Expand" }.count == 2)
        try toggle(host)
        try toggle(host)
        #expect(host.texts == ["First", "Branch", "Leaf", "Sibling", "Last"])
        tree.folders.swapAt(0, 1)
        tree.folders[1].children?[0].children?[0].name = "Renamed"
        host.flush()
        host.finishAnimations()
        #expect(host.texts == ["Last", "First", "Branch", "Renamed", "Sibling"])
        #expect(host.allViews.filter { $0.accessibility?.label == "Collapse" }.count == 2)
        #expect(host.allViews.filter { $0.accessibility?.label == "Expand" }.count == 1)
        try toggle(host, "Collapse")
        #expect(host.texts == ["Last", "First"])
    }

    @Test func savedBindingFollowsItsAncestorsAndCannotRestoreRemovedChildren() throws {
        let model = Tree()
        var saved: Binding<Folder>?
        var animated = false
        let binding = Binding(get: { model.folders }, set: { model.folders = $0; animated = $1.animation != nil })
        let host = TestHost(OutlineGroup(binding, id: \.key, children: \.children) { $folder in
            let _ = { if folder.key == 111 { saved = $folder } }()
            Text(folder.name)
        })
        for name in ["First", "Branch"] {
            host.tap(name)
            host.finishAnimations()
        }
        let field = try #require(saved)
        model.folders.swapAt(0, 1)
        model.folders[1].children?.swapAt(0, 1)
        field.animation(.linear).name.wrappedValue = "Changed"
        #expect(animated)
        #expect(model.folders[1].children?[1].children?.first?.name == "Changed")
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Changed"))
        model.folders[1].children = nil
        field.name.wrappedValue = "Late"
        #expect(model.folders[1].children == nil)
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Changed"))
    }

    @Test func boundRootAndReadOnlyKeyedRoot() throws {
        let tree = Tree()
        let root = Binding(get: { tree.items[0] }, set: { tree.items[0] = $0 })
        let host = TestHost(OutlineGroup(root, children: \.children) { $item in
            if item.children != nil { Text(item.name) }
            else { Button(item.name) { item.name = "Saved" } }
        })
        host.tap("Root")
        host.finishAnimations()
        host.tap("Child")
        #expect(tree.items[0].children?.first?.name == "Saved")
        #expect(host.texts.contains("Saved"))
        let keyed = TestHost(OutlineGroup(tree.folders[0], id: \.key, children: \.children) { Text($0.name) })
        keyed.tap("First")
        keyed.finishAnimations()
        #expect(keyed.texts == ["First", "Branch", "Sibling"])
    }

    @Test func hierarchicalListsSelectTheChildRatherThanTheGroup() throws {
        let tree = Tree()
        let single = Binding(get: { tree.selection }, set: { tree.selection = $0 })
        let first = TestHost(List(tree.folders, id: \.key, children: \.children, selection: single) {
            Text($0.name)
        }, size: CGSize(width: 380, height: 600), interfaceFamily: .phone)
        try toggle(first)
        first.tap("Sibling")
        #expect(tree.selection == 12)
        try toggle(first)
        first.tap("Leaf")
        #expect(tree.selection == 111)

        let multiple = Binding(get: { tree.multiple }, set: { tree.multiple = $0 })
        let items = Binding(get: { tree.items }, set: { tree.items = $0 })
        let second = TestHost(List(items, children: \.children, selection: multiple) { $item in
            Text(item.name)
        }.environment(\.editMode, .constant(.active)), size: CGSize(width: 380, height: 600), interfaceFamily: .phone)
        try toggle(second)
        second.tap("Child")
        #expect(tree.multiple == [4])
        second.tap("Root")
        #expect(tree.multiple == [3, 4])
    }

    @Test func boundKeyedListUpdatesAnExpandedChildAndKeepsItsSelection() throws {
        let tree = Tree()
        let roots = Binding(get: { tree.folders }, set: { tree.folders = $0 })
        let selection = Binding(get: { tree.selection }, set: { tree.selection = $0 })
        let host = TestHost(List(roots, id: \.key, children: \.children, selection: selection) { $node in
            Text(node.name)
        }, size: CGSize(width: 380, height: 600), interfaceFamily: .phone)
        try toggle(host)
        host.tap("Sibling")
        #expect(tree.selection == 12)
        tree.folders[0].children?.swapAt(0, 1)
        tree.folders[0].children?[0].name = "Updated"
        host.flush()
        host.finishAnimations()
        #expect(host.texts == ["First", "Updated", "Branch", "Last"])
        #expect(tree.selection == 12)
        let keyed = TestHost(List(roots, id: \.key, children: \.children) { $folder in
            Button(folder.name) { folder.name += "!" }.buttonStyle(.plain)
        }, interfaceFamily: .phone)
        try toggle(keyed)
        keyed.tap("Updated")
        #expect(tree.folders[0].children?.first?.name == "Updated!")
        #expect(keyed.texts.contains("Updated!"))
    }

    @Test func tableRowsFromARootAreBuiltOnlyAsTheirParentsExpand() throws {
        let root = Tree().items[0]
        var visited: Set<Int> = []
        let group: OutlineGroup<[Item], Int, TableRow<Item>, TableRow<Item>, TableRow<Item>> =
            OutlineGroup(root, children: \.children) { item in
                let _ = visited.insert(item.id)
                TableRow(item).contextMenu { Button("Show") {} }
            }
        let rows = Table<Item>.entries(group)
        #expect(visited == [3])
        #expect(rows.count == 1 && rows.first?.contextMenu != nil)
        let host = TestHost(Table(of: Item.self) {
            TableColumn("Name") { Text($0.name) }
        } rows: {
            group
        })
        #expect(host.texts.contains("Root") && !host.texts.contains("Child"))
        #expect(visited == [3])
        try toggle(host, "Expand row")
        #expect(visited == [3, 4])
        #expect(host.texts.contains("Child"))
        try toggle(host, "Collapse row")
        #expect(!host.texts.contains("Child"))
    }

    @Test func tableDistinguishesLeavesFromEmptyFolders() throws {
        let data = [Item(id: 1, name: "Empty", children: []), Item(id: 2, name: "Leaf")]
        let host = TestHost(Table(of: Item.self) {
            TableColumn("Name") { Text($0.name) }
        } rows: {
            OutlineGroup(data, children: \.children)
        })
        #expect(host.texts.contains("Empty") && host.texts.contains("Leaf"))
        #expect(host.allViews.filter { $0.accessibility?.label == "Expand row" }.count == 1)
        try toggle(host, "Expand row")
        #expect(host.allViews.filter { $0.accessibility?.label == "Collapse row" }.count == 1)
        let root = OutlineGroup(data[0], children: \.children)
        #expect(Table<Item>.entries(root).first?.value.name == "Empty")
        let collection = OutlineGroup(data, children: \.children) { TableRow($0) }
        #expect(Table<Item>.entries(collection).map(\.value.id) == [1, 2])
    }

    @Test func tableUsesTheSuppliedKeyAndStopsAtAnAncestor() throws {
        struct Folder: Identifiable {
            var id: Int
            var key: Int
            var name: String
            var children: [Folder]?
        }
        let loop = Folder(id: 3, key: 10, name: "Cycle")
        let child = Folder(id: 2, key: 11, name: "Folder", children: [loop])
        let parent = Folder(id: 1, key: 10, name: "First", children: [child])
        let single = OutlineGroup(parent, id: \.key, children: \.children) { TableRow($0) }
        let declared = Table<Folder>.entries(single)
        #expect(declared.map(\.rowID) == [10])
        #expect(declared.first?.outlineChildren?().map(\.rowID) == [11])
        let host = TestHost(Table(of: Folder.self) {
            TableColumn("Name") { Text($0.name) }
        } rows: {
            OutlineGroup([parent], id: \.key, children: \.children) { TableRow($0) }
        })
        try toggle(host, "Expand row")
        #expect(host.texts.contains("Folder"))
        try toggle(host, "Expand row")
        #expect(!host.texts.contains("Cycle"))
    }
}
