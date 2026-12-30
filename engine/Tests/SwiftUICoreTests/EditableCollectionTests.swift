import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct EditableCollectionTests {
    struct Item: Identifiable, Equatable {
        let id: Int
        var title: String
    }

    @Observable final class Model {
        var items = [Item(id: 11, title: "Elm"), Item(id: 23, title: "Oak"), Item(id: 47, title: "Fir")]
        var selected: Int?
        var checked: Set<Int> = []
        var asked: IndexSet?
    }

    private func row(_ name: String, in host: TestHost) throws -> HeadlessView {
        try #require(host.allViews.first { view in
            view.node?.actions.listGesture != nil && view.allDescendants.contains { $0.text == name }
        })
    }

    private func invoke(_ action: String, on name: String, in host: TestHost) throws {
        let cell = try row(name, in: host)
        let target = try #require(cell.accessibility?.actions.first { $0.kind == .named(action) })
        target.perform()
        host.flush()
        host.finishAnimations()
    }

    @Test func boundListMovesAndDeletesWithTheUpdatedOffsets() throws {
        struct Page: View {
            @Bindable var model: Model
            var body: some View {
                List($model.items, editActions: [.move, .delete]) { $item in
                    Text(item.title)
                        .deleteDisabled(item.id == 47)
                        .moveDisabled(item.id == 47)
                }
            }
        }
        let model = Model()
        let host = TestHost(Page(model: model), interfaceFamily: .phone)
        let protected = try row("Fir", in: host)
        #expect(protected.accessibility?.actions.isEmpty != false)
        try invoke("Move down", on: "Elm", in: host)
        #expect(model.items.map(\.id) == [23, 11, 47])
        #expect(host.texts == ["Oak", "Elm", "Fir"])
        try invoke("Delete", on: "Elm", in: host)
        #expect(model.items.map(\.id) == [23, 47])
        #expect(host.texts == ["Oak", "Fir"])
    }

    @Test func aLongEditableListBuildsBindingsOnDemand() throws {
        final class Visits { var made: Set<Int> = [] }
        let visits = Visits()
        let model = Model()
        model.items = (0..<5000).map { Item(id: $0, title: "Row \($0)") }
        let rows = Binding(get: { model.items }, set: { model.items = $0 })
        let host = TestHost(List(rows, editActions: .all) { $item in
            let _ = visits.made.insert(item.id)
            Button(item.title) { item.title += "!" }.buttonStyle(.plain)
        }, size: CGSize(width: 320, height: 300), interfaceFamily: .phone)
        #expect(visits.made.count < 40)
        host.scroll(to: CGPoint(x: 0, y: 4100))
        let title = try #require(host.texts.first)
        let index = try #require(Int(title.dropFirst(4)))
        #expect(index > 20)
        host.tap(title)
        #expect(model.items[index].title == title + "!")
        #expect(visits.made.count < 90)
    }

    @Test func explicitMoveAllowsTheAutomaticDelete() throws {
        struct Page: View {
            @Bindable var model: Model
            var body: some View {
                List {
                    ForEach($model.items, editActions: .all) { $item in
                        Text(item.title)
                    }.onMove { offsets, _ in model.asked = offsets }
                }
            }
        }
        let model = Model()
        let host = TestHost(Page(model: model), interfaceFamily: .phone)
        try invoke("Move down", on: "Oak", in: host)
        #expect(model.asked == IndexSet(integer: 1))
        #expect(model.items.map(\.id) == [11, 23, 47])
        try invoke("Delete", on: "Elm", in: host)
        #expect(model.items.map(\.id) == [23, 47])
    }

    @Test func explicitActionsOverrideOnlyTheirOwnEdit() throws {
        struct Page: View {
            @Bindable var model: Model
            var body: some View {
                List {
                    Text("Heading")
                    ForEach($model.items, id: \.id, editActions: .all) { $item in
                        Text(item.title)
                    }
                    .onDelete { model.asked = $0 }
                }
            }
        }
        let model = Model()
        let host = TestHost(Page(model: model), interfaceFamily: .phone)
        try invoke("Move up", on: "Oak", in: host)
        try invoke("Delete", on: "Oak", in: host)
        #expect(model.asked == IndexSet(integer: 0))
        #expect(model.items.map(\.id) == [23, 11, 47])
    }

    @Test(arguments: [true, false])
    func aStoredBindingFollowsIdentityAndCannotChangeAReplacement(editable: Bool) throws {
        var values = [Item(id: 0, title: ""), Item(id: 1, title: "A"), Item(id: 2, title: "B")].dropFirst()
        var animationReceived = false
        let data = Binding(get: { values }, set: { value, transaction in
            values = value
            animationReceived = transaction.animation != nil
        })
        var field: Binding<Item>?
        if editable {
            let rows = ForEach(data, editActions: .all) { $item in
                let _ = { field = $item }()
                Text(item.title)
            }
            #expect(rows.data.startIndex == 1)
            _ = rows.content(rows.data[rows.data.startIndex])
        } else {
            let rows = ForEach(data) { $item in Text(item.title) }
            field = rows.data.first?.binding
        }

        let binding = try #require(field)
        values.swapAt(1, 2)
        binding.animation(.linear).title.wrappedValue = "New"
        #expect(animationReceived)
        #expect(values.map(\.title) == ["B", "New"])
        values.removeLast()
        values.append(Item(id: 3, title: "Other"))
        #expect(binding.wrappedValue.title == "New")
        binding.title.wrappedValue = "Late"
        #expect(values.map(\.title) == ["B", "Other"])
    }

    @Test func plainBoundListEditsRowsWithoutSwipeActions() throws {
        struct Page: View {
            @Bindable var model: Model
            var body: some View {
                List($model.items) { $item in
                    Button(item.title) { item.title += "!" }.buttonStyle(.plain)
                }
            }
        }
        let model = Model()
        let host = TestHost(Page(model: model), interfaceFamily: .phone)
        host.tap("Oak")
        #expect(model.items[1].title == "Oak!")
        #expect(host.texts.contains("Oak!"))
        #expect(host.allViews.allSatisfy { ($0.node?.actions.listGesture?.flags ?? 0) == 0 })
    }

    @Test func boundListsPreserveSingleAndMultipleSelection() {
        struct Page: View {
            @Bindable var model: Model
            var body: some View {
                VStack {
                    List($model.items, editActions: .delete, selection: $model.selected) { $item in
                        Text(item.title)
                    }
                    List($model.items, id: \.id, editActions: .move, selection: $model.checked) { $item in
                        Text("Set " + item.title)
                    }
                }
            }
        }
        let model = Model()
        let host = TestHost(Page(model: model))
        host.tap("Elm")
        host.tap("Set Fir")
        #expect(model.selected == 11)
        #expect(model.checked == [47])
    }

    @Test func theCollectionDeterminesWhichEditsAreAvailable() {
        #expect(EditActions<[Int]>.all == [.delete, .move])
        #expect(EditActions<UnsafeMutableBufferPointer<Int>>.all == .move)
        #expect(EditActions<Range<Int>>.all.isEmpty)
    }
}
