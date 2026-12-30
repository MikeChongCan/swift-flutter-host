import Testing
import Foundation
import Observation
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor
struct LazyIndexTests {
    fileprivate final class Probe {
        var hashed = Set<Int>()
    }

    fileprivate struct Key: Hashable {
        let value: Int
        let probe: Probe

        static func == (lhs: Key, rhs: Key) -> Bool { lhs.value == rhs.value }

        func hash(into hasher: inout Hasher) {
            probe.hashed.insert(value)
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
        #expect(probe.hashed.allSatisfy { $0 < 100 })
        #expect(list.indexByID[id(7_999)] == 7_999)
        #expect(list.indexByID[id(-1)] == nil)
        #expect(list.indexByID[id(4)] == 4)
        #expect(FlatViewList([]).indexByID[id(0)] == nil)
    }

    @Test
    func separatedRunsPreserveSlotsAndSkipHiddenFactories() {
        var visits: [Int] = []
        var made: [Int] = []
        let item = ViewListElement { _ in fatalError("Unexpected mount") }
        func rows(_ count: Int, width: Int, start: Int) -> ViewList {
            let rows = FixedViewRows(count: count, width: width, id: {
                visits.append(start + $0)
                return AnyHashable(start + $0)
            }, item: { offset in
                made.append(start + offset)
                return ViewList(nodes: (0..<width).map { .nested(.index($0), ViewList(element: item)) })
            })
            return ViewList(nodes: [.fixed(rows)])
        }
        let list = ViewList(nodes: [
            .nested(.index(0), ViewList(element: item)),
            .nested(.index(1), rows(1000, width: 2, start: 0)),
            .nested(.index(2), ViewList(element: item)),
            .nested(.index(3), rows(5000, width: 3, start: 1000)),
            .nested(.index(4), ViewList(element: item))
        ])
        let flat = FlatViewList(list)
        #expect(flat.count == 17_003)
        #expect(visits.isEmpty && made.isEmpty)
        #expect(flat[2001].0 == ViewListID([.index(2)]))
        #expect(flat[2002].0 == ViewListID([.index(3), .explicit(1000), .index(0)]))
        #expect(flat[17001].0 == ViewListID([.index(3), .explicit(5999), .index(2)]))
        #expect(flat[17002].0 == ViewListID([.index(4)]))
        #expect(flat[2].0 == ViewListID([.index(1), .explicit(0), .index(1)]))
        #expect(made == [1000, 5999, 0])
        #expect(visits == made)
    }

    @Test
    func openingAStackVisitsOnlyTheFirstWindowOfTupleSlots() {
        let host = TestHost(ScrollView {
            LazyVStack(spacing: 0) {
                Text("Top").frame(height: 20)
                ForEach(0..<5000, id: \.self) { id in
                    Text("A \(id)").frame(height: 20)
                    Text("B \(id)").frame(height: 20)
                }
                Text("Bottom").frame(height: 20)
            }
        }, size: CGSize(width: 300, height: 200), interfaceFamily: .phone)
        #expect(host.texts.contains("Top") && host.texts.contains("A 0"))
        #expect(host.graph.tracer.counters.listElementVisits < 1000)
        host.scroll(to: CGPoint(x: 0, y: 200_000))
        #expect(host.texts.contains("Bottom") && host.texts.contains("B 4999"))
        host.scroll(to: .zero)
        #expect(host.texts.contains("Top") && host.texts.contains("A 0"))
    }

    fileprivate struct Line: Identifiable {
        let id: Key
        var title: String
    }

    @Observable fileprivate final class Lines {
        var rows: [Line]
        init(_ probe: Probe) {
            rows = (0..<1000).map { Line(id: Key(value: $0, probe: probe), title: "Item \($0)") }
        }
    }

    @Test
    func replacingAValueKeepsThePositionIndexUntilTheIDsChange() {
        struct Screen: View {
            let lines: Lines
            var body: some View {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(lines.rows) { row in
                            Text(row.title).frame(height: 20)
                            Text("Detail \(row.id.value)").frame(height: 20)
                        }
                    }
                }
            }
        }
        let probe = Probe()
        let lines = Lines(probe)
        let host = TestHost(Screen(lines: lines), size: CGSize(width: 300, height: 200), interfaceFamily: .phone)
        #expect(host.texts.contains("Item 0"))
        probe.hashed.removeAll()
        lines.rows[0].title = "Changed"
        host.flush()
        #expect(host.texts.contains("Changed"))
        // Sizing a lazy stack also probes the last row and binary-search pivots.
        #expect(probe.hashed.count < 100)
        lines.rows.swapAt(0, 999)
        host.flush()
        #expect(host.texts.contains("Item 999") && host.texts.contains("Detail 999"))
        #expect(!host.texts.contains("Changed"))
        lines.rows.removeFirst()
        host.flush()
        #expect(host.texts.contains("Item 1") && !host.texts.contains("Item 999"))
    }
}
