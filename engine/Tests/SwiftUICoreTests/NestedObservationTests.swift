import Dispatch
import Observation
import Testing
@testable import _SwiftUICore

@MainActor
struct NestedObservationTests {
    @Observable final class Model { var number = 0 }
    @MainActor private final class Counter { var value = 0 }

    @Test func childReevaluationRespectsTheParentsEqualityCutoff() {
        let graph = AttributeGraph()
        let scope = Subgraph(graph: graph)
        let inner = Model()
        let outer = Model()
        let child = makeObservedAttribute(scope) { inner.number }
        var calls = 0
        let parent = makeObservedAttribute(scope) {
            calls += 1
            return child.value + outer.number
        }
        #expect(parent.value == 0)
        for _ in 0..<8 {
            child.invalidate()
            #expect(parent.value == 0)
        }
        #expect(calls == 1)
        outer.number = 7
        #expect(parent.value == 7)
        #expect(calls == 2)
    }

    @Test func removingTheChildDoesNotConsumeTheParentSubscription() {
        let graph = AttributeGraph()
        let scope = Subgraph(graph: graph)
        let childScope = scope.makeChild()
        let inner = Model()
        let outer = Model()
        let child = makeObservedAttribute(childScope) { inner.number }
        let parent = makeObservedAttribute(scope) {
            _ = AnyAttribute.withoutDependencies { child.value }
            return outer.number
        }
        #expect(parent.value == 0)
        childScope.destroy()
        #expect(!parent.isDirty)
        outer.number = 5
        #expect(parent.value == 5)
    }

    @Test func anExternalReadDoesNotOwnItsOwnCancellationKey() {
        final class Lifetime: Sendable {}
        weak var kept: Lifetime?
        func read() {
            let scope = Subgraph(graph: AttributeGraph())
            let inner = Model()
            let child = makeObservedAttribute(scope) { inner.number }
            let lifetime = Lifetime()
            kept = lifetime
            _ = withObservationTracking {
                child.value
            } onChange: {
                withExtendedLifetime(lifetime) {}
                Issue.record("Destroying the child changed the external observation")
            }
            scope.destroy()
        }
        read()
        #expect(kept == nil)
    }

    @Test func retiringAnAttributeIsInvisibleToAnExternalObservation() {
        let scope = Subgraph(graph: AttributeGraph())
        let inner = Model()
        let outer = Model()
        let count = Counter()
        let child = makeObservedAttribute(scope) { inner.number }
        let result = withObservationTracking {
            child.value + outer.number
        } onChange: {
            MainActor.assumeIsolated { count.value += 1 }
        }
        #expect(result == 0)
        scope.destroy()
        #expect(count.value == 0)
        outer.number = 1
        #expect(count.value == 1)
    }

    @Test(arguments: [false, true])
    func endingAnExternalObservationReleasesItsRetiredChildReads(insideParent: Bool) {
        let graph = AttributeGraph()
        let probe = ObservationProbe()
        graph.observationProbe = probe
        let model = Model()
        let selection = Model()
        let count = Counter()
        for index in 0..<100 {
            let page = Subgraph(graph: graph)
            let child = makeObservedAttribute(page) { model.number }
            let sibling = makeObservedAttribute(page) { model.number }
            func read() -> Int {
                withObservationTracking {
                    child.value + sibling.value + selection.number
                } onChange: {
                    MainActor.assumeIsolated { count.value += 1 }
                }
            }
            let result = insideParent ? makeObservedAttribute(page, read).value : read()
            #expect(result == index)
            page.destroy()
            #expect(count.value == index)
            selection.number += 1
            #expect(count.value == index + 1)
        }
        withExtendedLifetime(model) { #expect(probe.snapshot().observations == 0) }
    }

    @Test func anArmedAppObservationLeavesTheNextRuleIndependent() {
        let scope = Subgraph(graph: AttributeGraph())
        let first = Model()
        let second = Model()
        let count = Counter()
        let wrapped = makeObservedAttribute(scope) { first.number }
        let plain = makeObservedAttribute(scope) { second.number }
        let result = withObservationTracking {
            wrapped.value
        } onChange: {
            MainActor.assumeIsolated { count.value += 1 }
        }
        #expect(result == 0)

        // The app still holds its first read. This rule must install its own.
        #expect(plain.value == 0)
        #expect(!plain.isDirty)
        second.number = 2
        #expect(plain.isDirty)
        #expect(plain.value == 2)
        #expect(count.value == 0)
        first.number = 1
        #expect(count.value == 1)
        #expect(wrapped.value == 1)
        #expect(!plain.isDirty)
        scope.destroy()
    }

    @Test func liveChildRearmsWhenTheEnclosingReadEnds() {
        let scope = Subgraph(graph: AttributeGraph())
        let model = Model()
        let selection = Model()
        let count = Counter()
        let child = makeObservedAttribute(scope) { model.number }
        let result = withObservationTracking {
            child.value + selection.number
        } onChange: {
            MainActor.assumeIsolated { count.value += 1 }
        }
        #expect(result == 0)
        selection.number += 1
        #expect(count.value == 1)
        #expect(child.value == 0)
        selection.number += 1
        #expect(!child.isDirty)
        model.number = 5
        #expect(child.value == 5)
        model.number = 6
        #expect(child.value == 6)
        #expect(count.value == 1)
        scope.destroy()
    }

    @Test func removingThePageInsideTheAppReadReleasesTheCaller() async {
        final class Lifetime: Sendable {}
        weak var kept: Lifetime?
        let graph = AttributeGraph()
        let probe = ObservationProbe()
        graph.observationProbe = probe
        func read() {
            let page = Subgraph(graph: graph)
            let child = makeObservedAttribute(page) { 42 }
            let lifetime = Lifetime()
            kept = lifetime
            withObservationTracking {
                #expect(child.value == 42)
                page.destroy()
            } onChange: {
                withExtendedLifetime(lifetime) {}
                Issue.record("Removing a page published a change")
            }
        }
        read()
        #expect(graph.liveAttributeCount == 0)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(kept == nil)
        #expect(probe.snapshot().observations == 0)
    }
}
