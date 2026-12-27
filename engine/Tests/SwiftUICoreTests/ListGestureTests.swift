import Foundation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct ListGestureTests {
    private struct Screen: View {
        let model: FruitListModel
        var body: some View {
            VStack {
                EditButton()
                List {
                    ForEach(model.items, id: \.self) { name in
                        Text(name)
                            .moveDisabled(name == "Banana")
                            .deleteDisabled(name == "Banana")
                    }
                    .onDelete { model.items.remove(atOffsets: $0) }
                    .onMove { model.items.move(fromOffsets: $0, toOffset: $1) }
                }
            }
        }
    }

    private func row(_ host: TestHost, _ name: String) throws -> HeadlessView {
        try #require(host.allViews.first { view in
            view.node?.actions.listGesture != nil && view.allDescendants.contains { $0.text == name }
        })
    }

    private func send(_ row: HeadlessView, _ phase: Int, x: CGFloat = 0, y: CGFloat = 0) {
        row.node?.actions.listGesture?.handle(phase, translation: CGSize(width: x, height: y))
    }

    @Test func swipeOpensOneRowAndProtectsDisabledActions() throws {
        let model = FruitListModel()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        let first = try row(host, "Apple")
        let middle = try row(host, "Banana")
        let last = try row(host, "Cherry")
        #expect(first.node?.actions.listGesture?.flags == 34)
        #expect(middle.node?.actions.listGesture?.flags == 0)
        #expect(first.accessibility?.actions.map(\.kind) == [.named("Delete"), .named("Move down")])
        send(middle, 0)
        send(middle, 2, x: -400)
        send(first, 0)
        send(first, 1, x: -70)
        host.flush()
        #expect(first.children.last?.frame.minX == -70)
        send(first, 6)
        host.flush()
        #expect(first.children.last?.frame.minX == 0)
        #expect(model.items.count == 3)
        send(first, 0)
        send(first, 2, x: -70)
        host.flush()
        #expect(first.node?.actions.listGesture?.flags == 42)
        #expect(host.texts.contains("Delete"))
        send(last, 0)
        send(last, 2, x: -70)
        host.flush()
        #expect(first.node?.actions.listGesture?.flags == 34)
        #expect(last.node?.actions.listGesture?.flags == 42)
        #expect(host.views(withText: "Delete").count == 1)
        host.tap("Delete")
        #expect(model.items == ["Apple", "Banana"])
        send(first, 0)
        send(first, 2, x: -400)
        send(first, 2, x: -400)
        host.flush()
        #expect(model.items == ["Banana"])
    }

    @Test func rtlUsesPhysicalDirectionsAndFullSwipePolicy() throws {
        let model = FruitListModel()
        let view = List {
            Text("Row")
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button("Pin") { model.log.append("pin") }.tint(.blue)
                }
                .swipeActions {
                    Button("Flag") { model.log.append("flag") }
                    Button("Mute") { model.log.append("mute") }
                }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.accessibility3)
        let host = TestHost(view, interfaceFamily: .phone)
        let item = try row(host, "Row")
        #expect(item.node?.actions.listGesture?.flags == 33)
        send(item, 0)
        send(item, 2, x: -390)
        host.flush()
        #expect(model.log.isEmpty)
        #expect(item.children.last?.frame.minX ?? 0 < 0)
        #expect(host.view(withText: "Pin") != nil)
        host.tap("Pin")
        #expect(model.log == ["pin"])
        send(item, 0)
        send(item, 2, x: 390)
        host.flush()
        #expect(model.log == ["pin", "flag"])
    }

    @Test func heldDragUsesOffsetsWithinItsForEachAndCancels() throws {
        let model = FruitListModel()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        let item = try row(host, "Apple")
        let middle = try row(host, "Banana")
        let distance = middle.absoluteFrame.midY - item.absoluteFrame.midY + 1
        send(item, 3)
        send(item, 4, y: distance)
        host.flush()
        #expect(item.node?.actions.listGesture?.flags == 162)
        #expect(item.allDescendants.contains { view in
            if case .color(let color) = view.content { return color.opacity == 1 }
            return false
        })
        #expect(!host.needsFlush && !host.graph.needsUpdate)
        send(item, 6)
        send(item, 5, y: distance)
        host.flush()
        #expect(model.items == ["Apple", "Banana", "Cherry"])
        #expect(item.node?.actions.listGesture?.flags == 34)
        #expect(!host.needsFlush && !host.graph.needsUpdate)
        send(item, 3)
        send(item, 5, y: distance)
        send(item, 5, y: distance)
        host.flush()
        #expect(model.items == ["Banana", "Apple", "Cherry"])
        let last = try row(host, "Cherry")
        send(last, 3)
        send(last, 5, y: -1000)
        host.flush()
        #expect(model.items == ["Cherry", "Banana", "Apple"])
    }

    @Test func editButtonChangesSiblingListAndIsScopedToTheWindow() throws {
        let model = FruitListModel()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        let other = TestHost(Screen(model: model), interfaceFamily: .phone)
        host.tap("Edit")
        #expect(host.texts.contains("Done"))
        #expect(other.texts.contains("Edit"))
        let first = try row(host, "Apple")
        #expect(first.node?.actions.listGesture?.flags == 2)
        #expect(host.allViews.filter { $0.node?.actions.listGesture?.flags == 18 }.count == 2)
        #expect(host.allViews.filter { $0.accessibility?.label == "Delete" }.count == 2)
        host.tap("Done")
        #expect(first.node?.actions.listGesture?.flags == 34)
        #expect(host.allViews.allSatisfy { $0.node?.actions.listGesture?.flags != 18 })
        #expect(EditMode.transient.isEditing && !EditMode.inactive.isEditing)
    }

    @Test func disabledRowsAndButtonsIgnoreAllPhases() throws {
        let model = FruitListModel()
        let view = List {
            Text("Locked").swipeActions { Button("Remove") { model.log.append("remove") } }.disabled(true)
            Text("Row").swipeActions { Button("Pin") { model.log.append("pin") }.disabled(true) }
        }
        let host = TestHost(view, interfaceFamily: .phone)
        let locked = try row(host, "Locked")
        #expect(locked.node?.actions.listGesture?.flags == 0)
        send(locked, 0)
        send(locked, 2, x: -400)
        let item = try row(host, "Row")
        send(item, 0)
        send(item, 2, x: -400)
        host.flush()
        #expect(item.accessibility?.actions.isEmpty == true)
        #expect(model.log.isEmpty)
    }
}
