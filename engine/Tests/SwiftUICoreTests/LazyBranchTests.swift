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
