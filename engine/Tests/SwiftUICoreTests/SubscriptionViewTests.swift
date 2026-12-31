import Combine
import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct SubscriptionViewTests {
    private final class Log {
        var values: [String] = []
    }

    @Test func changingThePublisherDisconnectsTheOldSourceAndUsesTheCurrentAction() {
        struct Page: View {
            let stream: PassthroughSubject<Int, Never>
            let prefix: String
            let log: Log
            var body: some View {
                Text(prefix).onReceive(stream) { log.values.append("\(prefix) \($0)") }
            }
        }
        let a = PassthroughSubject<Int, Never>(), b = PassthroughSubject<Int, Never>()
        let log = Log()
        let host = TestHost(Page(stream: a, prefix: "first", log: log))
        a.send(1)
        host.graph.setRootView(Page(stream: a, prefix: "second", log: log))
        host.flush()
        a.send(2)
        host.graph.setRootView(Page(stream: b, prefix: "second", log: log))
        host.flush()
        a.send(3)
        b.send(4)
        #expect(log.values == ["first 1", "second 2", "second 4"])
    }

    @Test func aGroupHasOneSubscriptionUntilTheLastRowDisappears() {
        struct Page: View {
            let stream: PassthroughSubject<String, Never>
            let count: Int
            let log: Log
            var body: some View {
                VStack {
                    Group {
                        if count > 0 { Text("first") }
                        if count > 1 { Text("second") }
                    }.onReceive(stream) { log.values.append($0) }
                }
            }
        }
        let stream = PassthroughSubject<String, Never>()
        let log = Log()
        let host = TestHost(Page(stream: stream, count: 2, log: log))
        stream.send("both")
        for (count, message) in [(1, "one"), (0, "neither"), (2, "both again")] {
            host.graph.setRootView(Page(stream: stream, count: count, log: log))
            host.flush()
            #expect(host.texts.count == count)
            stream.send(message)
        }
        #expect(log.values == ["both", "one", "both again"])
    }

    @Test func directSubscriptionUpdatesContentWithoutReplayingTheCurrentValue() {
        let stream = CurrentValueSubject<Int, Never>(50)
        let log = Log()
        func page(_ label: String) -> SubscriptionView<CurrentValueSubject<Int, Never>, Text> {
            SubscriptionView(content: Text(label), publisher: stream) { value in
                log.values.append("\(label) \(value)")
            }
        }
        let host = TestHost(page("one"))
        #expect(log.values == ["one 50"])
        host.graph.setRootView(page("two"))
        host.flush()
        #expect(host.texts == ["two"])
        stream.send(51)
        host.graph.tearDown()
        stream.send(52)
        #expect(log.values == ["one 50", "two 51"])
    }

    @Test func anEventSentByOnAppearReachesTheSubscription() {
        let stream = PassthroughSubject<String, Never>()
        let log = Log()
        let host = TestHost(Text("view")
            .onReceive(stream) { log.values.append($0) }
            .onAppear { stream.send("appeared") })
        #expect(host.texts == ["view"])
        #expect(log.values == ["appeared"])
    }

    @Test func queuedValuesCannotCrossAChangeOfSourceOrTeardown() async throws {
        let a = PassthroughSubject<String, Never>(), b = PassthroughSubject<String, Never>()
        let log = Log()
        func page(_ stream: PassthroughSubject<String, Never>) -> some View {
            Text("listen").onReceive(stream) { log.values.append($0) }
        }
        func enqueue(_ value: String, on stream: PassthroughSubject<String, Never>) throws {
            // Hold the main thread until send returns so delivery is still
            // pending when the graph is updated below.
            let sent = DispatchSemaphore(value: 0)
            nonisolated(unsafe) let subject = stream
            DispatchQueue.global().async {
                subject.send(value)
                sent.signal()
            }
            try #require(sent.wait(timeout: .now() + 5) == .success)
        }
        func drain() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        let host = TestHost(page(a))
        try enqueue("old", on: a)
        host.graph.setRootView(page(b))
        host.flush()
        try enqueue("current", on: b)
        await drain()
        #expect(log.values == ["current"])
        try enqueue("late", on: b)
        host.graph.tearDown()
        await drain()
        #expect(log.values == ["current"])
    }
}
