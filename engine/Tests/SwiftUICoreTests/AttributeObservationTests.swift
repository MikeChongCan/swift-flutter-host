import Dispatch
import Observation
import Testing
@testable import _SwiftUICore

@MainActor
struct AttributeObservationTests {
    @Observable final class Model {
        var value = 0
        var detail = 0
    }

    @Test func aRuleThatStopsReadingAModelDropsItsDependency() {
        let graph = AttributeGraph()
        let scope = Subgraph(graph: graph)
        let enabled = Attribute(scope, value: true)
        let model = Model()
        var runs = 0
        let output = makeObservedAttribute(scope) {
            runs += 1
            return enabled.value ? model.value : 0
        }
        output.isEager = true
        graph.update()
        enabled.setValue(false)
        graph.update()
        #expect(runs == 2)
        // Both evaluations returned zero. The dependency still changed.
        model.value = 5
        #expect(!output.isDirty)
        graph.update()
        #expect(runs == 2)
        enabled.setValue(true)
        graph.update()
        #expect(output.value == 5)
        model.value = 6
        #expect(output.value == 6)
    }

    @Test func rebuildingAnUnchangedRuleLeavesOneCurrentObserver() {
        let graph = AttributeGraph()
        let scope = Subgraph(graph: graph)
        let model = Model()
        let output = makeObservedAttribute(scope) { model.value + model.detail }
        for _ in 0..<32 {
            output.invalidate()
            _ = output.value
        }
        // Dirty flags coalesce. Count notifications before coalescing.
        var notifications = 0
        graph.willChangeSource = { notifications += 1 }
        model.value = 1
        model.detail = 2
        #expect(notifications == 1)
        #expect(output.value == 3)
        model.detail = 4
        #expect(notifications == 2)
        #expect(output.value == 5)
        scope.destroy()
        model.value = 3
        #expect(notifications == 2)
    }

    @Test func replacingTheRuleAlsoEndsTrackingWhenItsSuccessorDoesNotObserve() {
        let scope = Subgraph(graph: AttributeGraph())
        let model = Model()
        let output = makeObservedAttribute(scope) { model.value }
        #expect(output.value == 0)
        output.setRule { 9 }
        var notifications = 0
        scope.graph.willChangeSource = { notifications += 1 }
        model.value = 2
        #expect(notifications == 0)
        #expect(output.value == 9)
        #expect(!output.isDirty)
    }

    @Test func returningBeforeTheTrackingCallRetiresTheOldRead() {
        let scope = Subgraph(graph: AttributeGraph())
        let enabled = Attribute(scope, value: true)
        let model = Model()
        let output = Attribute<Int>(scope)
        output.setRule { [unowned output] in
            guard enabled.value else { return 0 }
            return observingChanges(invalidating: output) { model.value }
        }
        #expect(output.value == 0)
        enabled.setValue(false)
        #expect(output.value == 0)
        model.value = 42
        #expect(!output.isDirty)
    }

    @Test func queuedChangesApplyOnlyToTheEvaluationThatObservedThem() async throws {
        let scope = Subgraph(graph: AttributeGraph())
        let pulse = Pulse()
        let output = makeObservedAttribute(scope) { pulse.value }
        #expect(output.value == 0)
        try pulse.enqueue()
        // The callback has been queued, but this actor has not yielded yet.
        output.invalidate()
        #expect(output.value == 0)
        await drainMainQueue()
        #expect(!output.isDirty)
        try pulse.enqueue()
        await drainMainQueue()
        #expect(output.isDirty)
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

private final class Pulse: Observable, Sendable {
    private let registrar = ObservationRegistrar()
    var value: Int {
        registrar.access(self, keyPath: \.value)
        return 0
    }

    func enqueue() throws {
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [self] in
            registrar.withMutation(of: self, keyPath: \.value) {}
            sent.signal()
        }
        try #require(sent.wait(timeout: .now() + 5) == .success)
    }
}
