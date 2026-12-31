import Foundation
import Observation
import Testing
@testable import _SwiftUICore

#if compiler(>=6.4)
@MainActor
struct ObservationDeliveryTests {
    @available(macOS 27, iOS 27, tvOS 27, watchOS 27, visionOS 27, *)
    @Test func aFrameDuringABackgroundWriteDoesNotLoseTheNewValue() async {
        let page = Subgraph(graph: AttributeGraph())
        let model = PausedWrite()
        let value = makeObservedAttribute(page) { model.value }
        #expect(value.value == 0)

        let events = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            model.change {
                events.continuation.yield()
                resume.wait()
            }
            events.continuation.finish()
        }

        // A frame drains any pending invalidation while the old value is still readable.
        for await _ in events.stream {
            await drainMainQueue()
            #expect(value.value == 0)
            resume.signal()
        }
        await drainMainQueue()
        #expect(model.value == 1)
        #expect(value.value == 1)
        page.destroy()
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

private final class PausedWrite: Observable, @unchecked Sendable {
    private let registrar = ObservationRegistrar()
    private let lock = NSLock()
    private var stored = 0

    var value: Int {
        registrar.access(self, keyPath: \.value)
        return lock.withLock { stored }
    }

    func change(_ beforeWriting: () -> Void) {
        registrar.withMutation(of: self, keyPath: \.value) {
            beforeWriting()
            lock.withLock { stored = 1 }
        }
    }
}
#endif
