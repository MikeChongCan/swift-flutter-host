import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct LazySiblingTests {
    private struct Framed: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.frame(height: 32)
        }
    }

    private final class Visits {
        var made: Set<Int> = []
        var selected: Int?
    }

    @Test(arguments: [false, true])
    func aListBuildsStyledButtonsAndFixedSiblingsOnDemand(twoRows: Bool) throws {
        func make(_ count: Int) -> (TestHost, Visits) {
            let visits = Visits()
            let list = List {
                if twoRows {
                    ForEach(0..<count, id: \.self) { id in
                        let _ = visits.made.insert(id)
                        Button("Choose \(id)") { visits.selected = id }.buttonStyle(Framed())
                        Text("Detail \(id)")
                    }
                } else {
                    ForEach(0..<count, id: \.self) { id in
                        let _ = visits.made.insert(id)
                        Button("Choose \(id)") { visits.selected = id }.buttonStyle(Framed())
                    }
                }
            }
            return (TestHost(list, size: CGSize(width: 320, height: 300), interfaceFamily: .phone), visits)
        }

        let (small, _) = make(100)
        let (host, visits) = make(5_000)
        #expect(host.texts == small.texts)
        #expect(host.texts.contains("Detail 1") == twoRows)
        #expect(visits.made.count < 40)
        #expect(host.graph.graph.liveAttributeCount <= small.graph.graph.liveAttributeCount + 32)
        host.scroll(to: CGPoint(x: 0, y: 4_100))
        let label = try #require(host.texts.first { $0.hasPrefix("Choose ") })
        let distant = try #require(Int(label.dropFirst("Choose ".count)))
        #expect(distant > 20)
        host.tap(label)
        #expect(visits.selected == distant)
        host.scroll(to: .zero)
        try #require(host.texts.contains("Choose 1"))
        host.tap("Choose 1")
        #expect(visits.selected == 1)
        #expect(visits.made.count < 100)
    }

    enum Container: CaseIterable {
        case stack, list

        @MainActor @ViewBuilder
        func wrap<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
            switch self {
            case .stack: ScrollView { LazyVStack(spacing: 0, content: rows) }
            case .list: List(content: rows).listStyle(.plain)
            }
        }
    }

    @Observable final class ShapeOffset { var value = 0 }

    @Test(arguments: Container.allCases)
    func theFirstSiblingMayContributeOneTwoOrNoRows(container: Container) {
        func check<Head: View>(@ViewBuilder _ first: @escaping (Int) -> Head) {
            let shift = ShapeOffset()
            let screen = container.wrap {
                ForEach(0..<3, id: \.self) { id in
                    first((id + shift.value) % 3)
                    Text("End \(id)")
                }
            }
            let host = TestHost(screen, interfaceFamily: .phone)
            #expect(host.texts == ["One", "End 0", "Two", "Three", "End 1", "End 2"])
            shift.value = 1
            host.flush()
            #expect(host.texts == ["Two", "Three", "End 0", "End 1", "One", "End 2"])
        }
        check { id in
            id == 0 ? AnyView(Text("One")) :
                id == 1 ? AnyView(Group { Text("Two"); Text("Three") }) : AnyView(EmptyView())
        }
        check { id in
            Group {
                if id == 0 { Text("One") }
                if id == 1 { Text("Two"); Text("Three") }
            }
        }
        check { id in
            if id == 0 { Text("One") } else if id == 1 { Text("Two"); Text("Three") } else { EmptyView() }
        }
    }

    @Observable final class Model {
        var ids = Array(0..<500)
    }

    private struct Counter: View {
        let name: String
        @State private var count = 0
        var body: some View {
            Button("\(name) \(count)") { count += 1 }.buttonStyle(Framed())
        }
    }

    private struct Screen: View {
        let container: Container
        let model: Model
        var body: some View {
            container.wrap {
                ForEach(model.ids, id: \.self) { id in
                    Counter(name: "A\(id)").transition(.opacity)
                    Counter(name: "B\(id)").transition(.opacity)
                    Counter(name: "C\(id)").transition(.opacity)
                }
            }
        }
    }

    @Test(arguments: Container.allCases)
    func threeSiblingsKeepTheirStateAndAnimateThroughEdits(container: Container) throws {
        let model = Model()
        let host = TestHost(Screen(container: container, model: model),
                            size: CGSize(width: 390, height: 890), interfaceFamily: .phone)
        host.tap("A1 0")
        host.tap("B1 0")
        host.tap("B1 1")
        host.tap("C2 0")
        host.finishAnimations()

        let kept = ["A1 1", "B1 2", "C1 0", "A2 0", "B2 0", "C2 1"]
        let added = ["A500 0", "B500 0", "C500 0"]
        func sample(_ name: String) throws -> (y: CGFloat, opacity: Double) {
            let row = try #require(host.view(withText: name))
            let path = sequence(first: row, next: { $0.superview })
            let offset = path.reduce(0) { $0 + $1.presentation.offset.height }
            return (row.absoluteFrame.minY + offset, path.reduce(1) { $0 * $1.presentation.opacity })
        }
        func edit(fading: [String], _ body: () -> Void) throws {
            let start = try kept.map { try sample($0).y }
            withAnimation(.linear(duration: 1), body)
            host.flush()
            host.advance(by: 0.5)
            let middle = try kept.map { try sample($0) }
            for label in fading {
                let alpha = try sample(label).opacity
                #expect(abs(alpha - 0.5) < 0.01, "\(label)")
            }
            host.finishAnimations()
            for (index, label) in kept.enumerated() {
                let row = try sample(label)
                #expect(row.opacity == 1 && middle[index].opacity == 1)
                #expect(abs(row.y - start[index]) > 50, "\(label)")
                #expect(abs(middle[index].y - (start[index] + row.y) / 2) < 1, "\(label)")
                #expect(host.views(withText: label).count == 1)
            }
        }

        try edit(fading: added) { model.ids.insert(500, at: 1) }
        for name in added { #expect(try sample(name).opacity == 1) }
        try edit(fading: []) { model.ids.move(fromOffsets: IndexSet(integer: 2), toOffset: 4) }
        #expect(try sample("A2 0").y < sample("A1 1").y)
        try edit(fading: added) { model.ids.remove(at: 1) }
        #expect(added.allSatisfy { !host.texts.contains($0) })
        host.tap("C1 0")
        #expect(host.texts.contains("C1 1") && host.texts.contains("C2 1"))
    }
}
