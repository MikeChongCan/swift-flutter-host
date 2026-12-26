// Not from OpenCombine, which has no MergeMany. Tested against Apple's Combine too (CompatTests/MergeManyTests.swift).

#if canImport(COpenCombineHelpers)
import COpenCombineHelpers
#endif

extension Publishers {

    /// The values of all `publishers` as they come. Finishes when all have finished, fails with the first one that fails.
    public struct MergeMany<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure

        public let publishers: [Upstream]

        public init(_ upstream: Upstream...) {
            publishers = upstream
        }

        public init<Upstreams: Swift.Sequence>(_ upstream: Upstreams) where Upstreams.Element == Upstream {
            publishers = Array(upstream)
        }

        public func merge(with other: Upstream) -> MergeMany {
            MergeMany(publishers + [other])
        }

        public func receive<Downstream: Subscriber>(subscriber: Downstream)
            where Failure == Downstream.Failure, Output == Downstream.Input
        {
            let inner = Inner(downstream: subscriber, count: publishers.count)
            subscriber.receive(subscription: inner)
            for (index, publisher) in publishers.enumerated() {
                publisher.subscribe(Inner<Downstream>.Side(inner: inner, index: index))
            }
            // Without publishers it ends at once.
            inner.deliver()
        }
    }
}

extension Publishers.MergeMany: Equatable where Upstream: Equatable {}

extension Publishers.MergeMany {
    /// While the demand has an end, one value of each publisher is asked for in advance and waits here.
    private final class Inner<Downstream: Subscriber>: Subscription
        where Downstream.Input == Upstream.Output, Downstream.Failure == Upstream.Failure
    {
        struct Side: Subscriber {
            let inner: Inner
            let index: Int
            let combineIdentifier = CombineIdentifier()

            func receive(subscription: Subscription) { inner.receive(subscription: subscription, at: index) }
            func receive(_ input: Upstream.Output) -> Subscribers.Demand { inner.receive(input, at: index) }
            func receive(completion: Subscribers.Completion<Upstream.Failure>) { inner.receive(completion: completion, at: index) }
        }

        private let downstream: Downstream
        private let lock = UnfairLock.allocate()
        /// Values of several threads reach `downstream` one after the other; a value that is sent while it gets one, inside it. Only `receive(_:at:)`
        /// waits for it: `request`, the end and `cancel` leave what is to do to the call that sends (`senders`), because that one may wait for them.
        private let downstreamLock = UnfairRecursiveLock.allocate()

        // All with `lock`, which is never held while something else is called.
        private var subscriptions: [Subscription?]
        private var waiting: [Upstream.Output?]
        private var running: Int
        private var demand = Subscribers.Demand.none
        private var isUnlimited = false
        /// Nothing more is sent, but `failure`.
        private var hasEnded = false
        private var failure: Subscribers.Completion<Upstream.Failure>?
        /// How many calls are sending a value that just came. Each calls `deliver` afterwards.
        private var senders = 0
        /// A value that waited is being sent. What comes meanwhile waits too, so that nothing waits for this one.
        private var isSendingWaiting = false
        /// One call of `deliver` runs at a time, or many publishers that send at once when asked would end up one inside the other. Others only ask
        /// it to look again.
        private var isDelivering = false
        private var looksAgain = false

        init(downstream: Downstream, count: Int) {
            self.downstream = downstream
            subscriptions = Array(repeating: nil, count: count)
            waiting = Array(repeating: nil, count: count)
            running = count
        }

        deinit {
            lock.deallocate()
            downstreamLock.deallocate()
        }

        func receive(subscription: Subscription, at index: Int) {
            lock.lock()
            guard !hasEnded, subscriptions[index] == nil else {
                lock.unlock()
                subscription.cancel()
                return
            }
            subscriptions[index] = subscription
            let first: Subscribers.Demand = isUnlimited ? .unlimited : .max(1)
            lock.unlock()
            subscription.request(first)
        }

        func receive(_ input: Upstream.Output, at index: Int) -> Subscribers.Demand {
            lock.lock()
            guard !hasEnded, demand > .none, !isSendingWaiting else {
                if !hasEnded { waiting[index] = input }
                lock.unlock()
                return .none
            }
            demand -= 1
            senders += 1
            lock.unlock()
            downstreamLock.lock()
            send(input)
            downstreamLock.unlock()
            lock.lock()
            senders -= 1
            lock.unlock()
            deliver()
            return .max(1)
        }

        func receive(completion: Subscribers.Completion<Upstream.Failure>, at index: Int) {
            lock.lock()
            subscriptions[index] = nil
            running -= 1
            var others: [Subscription] = []
            if case .failure = completion, !hasEnded {
                failure = completion
                others = end()
            }
            lock.unlock()
            others.forEach { $0.cancel() }
            deliver()
        }

        func request(_ demand: Subscribers.Demand) {
            lock.lock()
            self.demand += demand
            lock.unlock()
            deliver()
        }

        func cancel() {
            lock.lock()
            failure = nil
            let all = end()
            lock.unlock()
            all.forEach { $0.cancel() }
        }

        /// Sends what waits as far as it is asked for, and the end after the last value.
        func deliver() {
            lock.lock()
            looksAgain = true
            guard !isDelivering else { return lock.unlock() }
            isDelivering = true
            while looksAgain {
                looksAgain = false
                lock.unlock()
                while let (subscriptions, more) = step() { subscriptions.forEach { $0?.request(more) } }
                lock.lock()
            }
            isDelivering = false
            lock.unlock()
        }

        /// One value, or the end. Returns whom to ask for more after it; nil: nothing to do, or a call that sends goes on afterwards.
        private func step() -> ([Subscription?], Subscribers.Demand)? {
            lock.lock()
            guard senders == 0, !isSendingWaiting else {
                lock.unlock()
                return nil
            }
            var completion = failure
            failure = nil
            if !hasEnded {
                if demand > .none, let index = waiting.firstIndex(where: { $0 != nil }), let value = waiting[index] {
                    waiting[index] = nil
                    demand -= 1
                    isSendingWaiting = true
                    let subscription = subscriptions[index]
                    lock.unlock()
                    send(value)
                    lock.lock()
                    isSendingWaiting = false
                    lock.unlock()
                    return ([subscription], .max(1))
                }
                if demand == .unlimited, !isUnlimited {
                    isUnlimited = true
                    let all = subscriptions
                    lock.unlock()
                    return (all, .unlimited)
                }
                if running == 0, !waiting.contains(where: { $0 != nil }) {
                    completion = .finished
                    _ = end()
                }
            }
            lock.unlock()
            if let completion { downstream.receive(completion: completion) }
            return nil
        }

        /// With the lock. Returns what is to be cancelled without it.
        private func end() -> [Subscription] {
            hasEnded = true
            defer {
                subscriptions = subscriptions.map { _ in nil }
                waiting = waiting.map { _ in nil }
            }
            return subscriptions.compactMap { $0 }
        }

        /// The end can have come while this value waited for `downstreamLock`.
        private func send(_ value: Upstream.Output) {
            lock.lock()
            let isOver = hasEnded
            lock.unlock()
            guard !isOver else { return }
            let more = downstream.receive(value)
            guard more > .none else { return }
            lock.lock()
            demand += more
            lock.unlock()
        }
    }
}
