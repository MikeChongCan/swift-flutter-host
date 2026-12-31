import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct BindingCollectionTests {
    struct Item: Identifiable {
        let id: Int
        var name: String
    }

    @Test func sliceIndicesAndWritesRetainTheirTransaction() throws {
        var data = [Item(id: 10, name: "A"), Item(id: 11, name: "B"), Item(id: 12, name: "C")][1...]
        var animated = false
        let rows = Binding(get: { data }, set: { data = $0; animated = $1.animation != nil })
        func ids<C: RandomAccessCollection>(_ values: C) -> [Int] where C.Element == Binding<Item> {
            values.map(\.id)
        }
        #expect(ids(rows) == [11, 12])
        #expect(rows.indices == 1..<3)
        #expect(rows.index(before: rows.endIndex) == 2)
        #expect(rows.distance(from: rows.startIndex, to: rows.endIndex) == 2)
        let first = try #require(rows.animation(.linear).first)
        first.name.wrappedValue = "Edited"
        #expect(animated)
        #expect(data[1].name == "Edited")
        rows[2].name.wrappedValue = "Last"
        #expect(!animated)
        #expect(rows.reversed().map { $0.wrappedValue.name } == ["Last", "Edited"])
    }

    @Test func aListKeepsAKeyedBindingWhenEditActionsAreOmitted() throws {
        var items = [Item(id: 1, name: "A"), Item(id: 2, name: "B")]
        let data = Binding(get: { items }, set: { items = $0 })
        var saved: Binding<Item>?
        let host = TestHost(List(data) { $item in
            let _ = { if item.id == 1 { saved = $item } }()
            Text(item.name)
        }, interfaceFamily: .phone)
        #expect(host.texts.contains("B"))
        let field = try #require(saved)
        items.swapAt(0, 1)
        field.name.wrappedValue = "New"
        #expect(items.map(\.name) == ["B", "New"])
        items.removeLast()
        field.name.wrappedValue = "Late"
        #expect(items.map(\.name) == ["B"])
    }

    @Test func nestedBindingsWriteThroughAndAnExpiredIndexCannotAppend() {
        var values = [[1, 2], [3]]
        let matrix = Binding(get: { values }, set: { values = $0 })
        let cell = matrix[0][1]
        cell.wrappedValue = 7
        #expect(values == [[1, 7], [3]])
        values[0].removeLast()
        #expect(cell.wrappedValue == 7)
        cell.wrappedValue = 42
        #expect(values == [[1], [3]])
    }
}
