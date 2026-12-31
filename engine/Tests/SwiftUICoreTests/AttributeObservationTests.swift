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

    @Test func aSilentModelKeepsOnlyTheCurrentObservation() {
        let graph = AttributeGraph()
        let scope = Subgraph(graph: graph)
        let probe = ObservationProbe()
        graph.observationProbe = probe
        let model = Model()
        let output = makeObservedAttribute(scope) { model.value }
        _ = output.value
        let warm = probe.snapshot()
        #expect(warm.observations == 1)
        for _ in 0..<300 {
            output.invalidate()
            _ = output.value
            let page = scope.makeChild()
            let row = makeObservedAttribute(page) { model.value + model.detail }
            _ = row.value
            page.destroy()
        }
        let steady = probe.snapshot()
        #expect(steady.observations == warm.observations)
        #expect(steady.owners == 1)
        #expect(steady.retired == 0)
        output.setRule { 42 }
        #expect(probe.snapshot().observations == 0)
        scope.destroy()
        #expect(graph.liveAttributeCount == 0)
        withExtendedLifetime(model) {
            #expect(probe.snapshot().observations == 0)
        }
    }

    @Test func endingAChildDoesNotCancelTheParentOrAccumulateObservations() {
        let graph = AttributeGraph()
        let scope = Subgraph(graph: graph)
        let probe = ObservationProbe()
        graph.observationProbe = probe
        let model = Model()
        let parent = makeObservedAttribute(scope) {
            let child = scope.makeChild()
            let value = makeObservedAttribute(child) { model.detail }
            let result = AnyAttribute.withoutDependencies { value.value }
            child.destroy()
            return result + model.value
        }
        #expect(parent.value == 0)
        let warm = probe.snapshot()
        for _ in 0..<300 {
            parent.invalidate()
            _ = parent.value
        }
        #expect(probe.snapshot().observations == warm.observations)
        #expect(!parent.isDirty)
        model.value = 3
        #expect(parent.value == 3)
        scope.destroy()
        withExtendedLifetime(model) { #expect(probe.snapshot().observations == 0) }
    }

    @Test func droppingTheGraphRetiresAnUnfiredObservation() {
        let model = Model()
        let probe = ObservationProbe()
        func readOnce() {
            let graph = AttributeGraph()
            graph.observationProbe = probe
            let scope = Subgraph(graph: graph)
            let output = makeObservedAttribute(scope) { model.detail }
            #expect(output.value == 0)
            #expect(probe.snapshot().observations == 1)
        }
        readOnce()
        withExtendedLifetime(model) { #expect(probe.snapshot().observations == 0) }
    }

    @Test func cancellationLeavesOtherReadersOfTheSamePropertyAlone() {
        let scope = Subgraph(graph: AttributeGraph())
        let model = Model()
        let first = makeObservedAttribute(scope) { model.value }
        let second = makeObservedAttribute(scope) { model.value }
        #expect(first.value == second.value)
        first.setRule { 1 }
        #expect(first.value == 1)
        #expect(!second.isDirty)
        model.value = 2
        #expect(!first.isDirty)
        #expect(second.value == 2)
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
