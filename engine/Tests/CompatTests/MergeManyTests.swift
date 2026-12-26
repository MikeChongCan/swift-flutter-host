import Combine
import Foundation
import Testing

/// This file also passes on a Mac against Apple's Combine.
@Suite struct MergeManyTests {
    private struct Failure: Error, Equatable {}

    /// Asks only when told to.
    private final class Slow: Subscriber, @unchecked Sendable {
        var subscription: (any Subscription)?, values: [Int] = [], ends = 0, more = Subscribers.Demand.none
        func receive(subscription: any Subscription) { self.subscription = subscription }
        func receive(_ input: Int) -> Subscribers.Demand {
            values.append(input)
            return more
        }
        func receive(completion: Subscribers.Completion<Never>) { ends += 1 }
    }

    @Test func theValuesOfAListOfPublishersComeAsTheyAreSent() {
        let subjects = (0..<3).map { _ in PassthroughSubject<Int, Never>() }
        var log: [String] = []
        let running = Publishers.MergeMany(subjects).sink { _ in log.append("end") } receiveValue: { log.append("\($0)") }
        for (index, value) in [(2, 1), (0, 2), (2, 3), (1, 4)] { subjects[index].send(value) }
        subjects[0].send(completion: .finished)
        subjects[1].send(5)
        subjects[1].send(completion: .finished)
        #expect(log == ["1", "2", "3", "4", "5"])
        subjects[2].send(completion: .finished)
        #expect(log.last == "end" && log.count == 6)
        withExtendedLifetime(running) {}
    }

    @Test func notificationsAreMerged() {
        let names = ["a", "b"].map { Notification.Name("MergeManyTests.\($0)") }, center = NotificationCenter()
        var got: [Notification.Name] = []
        let running = Publishers.MergeMany(names.map { center.publisher(for: $0) }).sink { got.append($0.name) }
        for name in names + names.reversed() { center.post(name: name, object: nil) }
        #expect(got == names + names.reversed())
        running.cancel()
        center.post(name: names[0], object: nil)
        #expect(got.count == 4)
    }

    @Test func theFirstFailureEndsAll() {
        let a = PassthroughSubject<Int, Failure>(), b = PassthroughSubject<Int, Failure>()
        var values: [Int] = [], ends: [Subscribers.Completion<Failure>] = [], cancelled = 0
        let running = Publishers.MergeMany(a.handleEvents(receiveCancel: { cancelled += 1 }), b.handleEvents(receiveCancel: { cancelled += 1 }))
            .sink { ends.append($0) } receiveValue: { values.append($0) }
        a.send(1)
        b.send(completion: .failure(Failure()))
        a.send(2)
        a.send(completion: .finished)
        #expect(values == [1] && ends == [.failure(Failure())] && cancelled == 1)
        withExtendedLifetime(running) {}
    }

    @Test func withoutPublishersItEndsAtOnce() {
        var ends = 0
        let running = Publishers.MergeMany([Just<Int>]()).sink { _ in ends += 1 } receiveValue: { _ in }
        #expect(ends == 1)
        withExtendedLifetime(running) {}
    }

    @Test func finitePublishersGiveAllTheirValues() {
        var values: [Int] = [], ends = 0
        let running = Publishers.MergeMany([1...3, 4...5, 6...6].map { Publishers.Sequence<ClosedRange<Int>, Never>(sequence: $0) })
            .merge(with: Publishers.Sequence(sequence: 7...8)).sink { _ in ends += 1 } receiveValue: { values.append($0) }
        #expect(values == Array(1...8) && ends == 1)
        withExtendedLifetime(running) {}
    }

    @Test func noMoreComeThanAreAskedFor() {
        let slow = Slow()
        Publishers.MergeMany([[1, 2, 3], [10, 20]].map { $0.publisher }).subscribe(slow)
        #expect(slow.values.isEmpty && slow.ends == 0)
        slow.subscription?.request(.max(1))
        #expect(slow.values.count == 1)
        slow.subscription?.request(.max(2))
        #expect(slow.values.count == 3)
        slow.subscription?.request(.unlimited)
        #expect(slow.values.sorted() == [1, 2, 3, 10, 20] && slow.values.filter { $0 < 10 } == [1, 2, 3] && slow.ends == 1)
    }

    @Test func aSubscriberMayAskWhileItGetsAValue() {
        let slow = Slow()
        slow.more = .max(1)
        Publishers.MergeMany([[1, 2, 3], [10, 20]].map { $0.publisher }).subscribe(slow)
        slow.subscription?.request(.max(1))
        #expect(slow.values.count >= 3 && slow.values.filter { $0 < 10 } == [1, 2, 3])
        // Apple's keeps what is asked for in the middle for the same publisher, so 10 comes only now; ours has sent it already.
        slow.subscription?.request(.max(1))
        #expect(slow.values.sorted() == [1, 2, 3, 10, 20] && slow.ends == 1)
    }

    @Test func theEndComesAfterTheLastValueAndNotInsideIt() {
        final class Asking: Subscriber {
            var subscription: (any Subscription)?, log: [String] = []
            func receive(subscription: any Subscription) { self.subscription = subscription }
            func receive(_ input: Int) -> Subscribers.Demand {
                log.append("\(input)")
                subscription?.request(.max(1))
                log.append("\(input) done")
                return .none
            }
            func receive(completion: Subscribers.Completion<Never>) { log.append("end") }
        }
        let asking = Asking()
        Publishers.MergeMany([[1].publisher]).subscribe(asking)
        asking.subscription?.request(.max(1))
        #expect(asking.log == ["1", "1 done", "end"])
    }

    @Test func askingDoesNotWaitForTheSubscriber() {
        final class Waiting: Subscriber, @unchecked Sendable {
            let other = DispatchQueue(label: "MergeManyTests")
            var subscription: (any Subscription)?, log: [String] = []
            func receive(subscription: any Subscription) { self.subscription = subscription }
            func receive(_ input: Int) -> Subscribers.Demand {
                log.append("\(input)")
                let isDone = DispatchSemaphore(value: 0)
                other.async {
                    self.subscription?.request(.max(1))
                    isDone.signal()
                }
                log.append(isDone.wait(timeout: .now() + 5) == .success ? "asked" : "blocked")
                return .none
            }
            func receive(completion: Subscribers.Completion<Never>) { log.append("end") }
        }
        let a = PassthroughSubject<Int, Never>(), waiting = Waiting()
        Publishers.MergeMany([a]).subscribe(waiting)
        waiting.subscription?.request(.max(1))
        a.send(1)
        a.send(2)
        a.send(completion: .finished)
        #expect(waiting.log == ["1", "asked", "2", "asked", "end"])
    }

    /// On a thread with a small stack.
    @Test func manyPublishersThatWaitedDoNotFillTheStack() async {
        let result: (Int, Int) = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let slow = Slow()
                Publishers.MergeMany((0..<5000).map { [$0, $0].publisher }).subscribe(slow)
                slow.subscription?.request(.unlimited)
                continuation.resume(returning: (slow.values.count, slow.ends))
            }
        }
        #expect(result == (10000, 1))
    }

    @Test func cancelledInTheMiddleItIsSilent() {
        let a = PassthroughSubject<Int, Never>(), b = PassthroughSubject<Int, Never>()
        var values: [Int] = [], ends = 0
        var running: AnyCancellable?
        running = Publishers.MergeMany([a, b]).sink { _ in ends += 1 } receiveValue: {
            values.append($0)
            if $0 == 2 { running?.cancel() }
        }
        for value in 1...4 { (value.isMultiple(of: 2) ? a : b).send(value) }
        a.send(completion: .finished)
        #expect(values == [1, 2] && ends == 0)
    }

    @Test func aValueSentFromTheSinkArrives() {
        let a = PassthroughSubject<Int, Never>()
        var values: [Int] = []
        let running = Publishers.MergeMany([a]).sink {
            values.append($0)
            if $0 < 3 { a.send($0 + 1) }
        }
        a.send(1)
        #expect(values == [1, 2, 3])
        withExtendedLifetime(running) {}
    }

    @Test func valuesOfManyThreadsComeOneAfterTheOther() {
        final class Box: @unchecked Sendable {
            let subjects = (0..<4).map { _ in PassthroughSubject<Int, Never>() }
            var sum = 0, count = 0, ends = 0
        }
        let box = Box()
        let running = Publishers.MergeMany(box.subjects).sink { _ in box.ends += 1 } receiveValue: {
            box.sum += $0
            box.count += 1
        }
        DispatchQueue.concurrentPerform(iterations: 4) { index in
            for value in 1...500 { box.subjects[index].send(value) }
            box.subjects[index].send(completion: .finished)
        }
        #expect(box.count == 2000 && box.sum == 4 * 125_250 && box.ends == 1)
        withExtendedLifetime(running) {}
    }
}
