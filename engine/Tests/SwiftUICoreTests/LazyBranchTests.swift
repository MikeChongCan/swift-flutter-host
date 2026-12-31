import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct LazyBranchTests {
    private struct Deferred: View {
        let name: String
        static var read: (() -> String)?
        var body: Never { fatalError() }

        static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
            read = { view.value.name }
            return _ViewListOutputs(list: ViewList(nodes: []))
        }
    }

    /// A label can change style between list selection and measurement of
    /// the outgoing branch. Do not force any of its children to read early.
    @Test func anOutgoingChildKeepsItsValueUntilReconciliation() {
        let host = TestHost(EmptyView())
        let graph = host.graph
        let inputs = _ViewListInputs(host: graph, subgraph: graph.rootSubgraph, environment: graph.environment,
                                     depth: 0, path: ViewPath("branch"), modifierContent: nil, animationScope: nil)
        func check<V: View>(_ original: V, _ replacement: V) {
            defer { Deferred.read = nil }
            let source = Attribute(graph.rootSubgraph, value: original)
            let list = V._makeViewList(view: _GraphValue(source), inputs: inputs).list
            var elements: [(ViewListID, ViewListElement)] = []
            list.flatten(into: &elements)
            source.setValue(replacement)
            #expect(Deferred.read?() == "Original")
        }

        let child = Deferred(name: "Original")
        typealias Either = _ConditionalContent<Deferred, Deferred>
        let first = Either(storage: .trueContent(child))
        let second = Either(storage: .falseContent(child))
        check(first, second)
        check(second, first)
        check(Optional(child), nil)
        check(AnyView(child), AnyView(EmptyView()))
    }
}

extension LazyBranchTests {
    @Test func revisitingModifiedBranchesReleasesTheirNestedLists() {
        struct Screen: View {
            let second: Bool
            let title: String
            var body: some View {
                VStack {
                    Group {
                        if second {
                            Text(title).id(1)
                        } else {
                            Text("First").id(0)
                        }
                    }
                    .padding(4)
                    .opacity(0.8)
                }
            }
        }
        let host = TestHost(Screen(second: false, title: ""))
        func show(_ second: Bool, _ title: String) {
            host.graph.setRootView(Screen(second: second, title: title))
            host.flush()
            #expect(host.texts == [second ? title : "First"])
        }
        show(true, "Second")
        show(false, "")
        let count = host.graph.graph.liveAttributeCount
        for index in 1...12 {
            show(true, "Open \(index)")
            show(true, "Edit \(index)")
            show(false, "")
        }
        #expect(host.graph.graph.liveAttributeCount == count)
    }
}
