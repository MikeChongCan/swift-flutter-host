import Testing
@testable import _SwiftUICore

@MainActor
struct LazyIndexTests {
    private final class Probe {
        var farthest = -1
    }

    private struct Key: Hashable {
        let value: Int
        let probe: Probe

        static func == (lhs: Key, rhs: Key) -> Bool { lhs.value == rhs.value }

        func hash(into hasher: inout Hasher) {
            probe.farthest = max(probe.farthest, value)
            hasher.combine(value)
        }
    }

    @Test
    func firstWindowDoesNotHashTheWholeList() {
        let probe = Probe()
        func id(_ index: Int) -> ViewListID {
            ViewListID([.explicit(Key(value: index, probe: probe))])
        }
        let item = ViewListElement { _ in fatalError("Looking up a position must not build the item") }
        var rows = (0..<8_000).map { (id($0), item) }
        rows.append((id(4), item))
        let list = FlatViewList(rows)

        #expect(list.indexByID[id(4)] == 4)
        #expect(list.indexByID[id(16)] == 16)
        #expect(probe.farthest < 100)
        #expect(list.indexByID[id(7_999)] == 7_999)
        #expect(list.indexByID[id(-1)] == nil)
        #expect(list.indexByID[id(4)] == 4)
        #expect(FlatViewList([]).indexByID[id(0)] == nil)
    }
}
