import CHost
import Foundation
import Testing
#if os(Windows)
import WinSDK
#endif

nonisolated(unsafe) private var isolateIsAlive = true

/// The wake-up thread, with a pipe or an auto-reset event in place of the main queue's handle. One test: there is one pump per process.
@Suite struct PumpTests {
    private var stats: sf_pump_stats { var stats = sf_pump_stats(); sf_pump_read_stats(&stats); return stats }

    /// Waits for the other thread, at most 2 seconds.
    private func reaches(_ condition: (sf_pump_stats) -> Bool) -> Bool {
        for _ in 0..<2000 {
            if condition(stats) { return true }
            pause(1)
        }
        return false
    }

    private func pause(_ milliseconds: Double) { Thread.sleep(forTimeInterval: milliseconds / 1000) }

    /// The handle that the pump waits on, and what signals it.
    private func makeHandle() -> (Int, () -> Void) {
        #if os(Windows)
        let event = CreateEventW(nil, false, false, nil)!
        return (Int(bitPattern: event), { SetEvent(event) })
        #else
        var pipes: [Int32] = [0, 0]
        #expect(pipe(&pipes) == 0)
        let output = pipes[1]
        return (Int(pipes[0]), { var value: UInt64 = 1; _ = write(output, &value, 8) })
        #endif
    }

    @Test func oneWakeAtATimeAcrossRestarts() {
        let (handle, signal) = makeHandle()
        let post: sf_post_fn = { _, _ in isolateIsAlive }

        // Work before a session: nothing is posted.
        #expect(sf_pump_start(handle))
        signal()
        pause(20)
        #expect(stats.posted == 0)

        // The first drain answers no wake. After it the pump waits, once.
        #expect(!sf_pump_begin_drain())
        sf_pump_end_drain(false)
        sf_pump_attach(post, 1, 7)
        pause(20)
        #expect(stats.posted == 0, "the first drain took the signal")

        // The handle stays readable while Dart is slow: still one wake.
        signal(); signal()
        #expect(reaches { $0.posted == 1 })
        pause(20)
        #expect(stats.posted == 1)
        #expect(stats.state == Int32(SF_PUMP_OUTSTANDING.rawValue))

        // A drain that began before the wake must not answer it.
        sf_pump_end_drain(false)
        #expect(stats.outstanding == 1)

        // Work that comes during a drain wakes again after the answer.
        let isAnswer = sf_pump_begin_drain()
        signal()
        sf_pump_end_drain(isAnswer)
        #expect(reaches { $0.posted == 2 && $0.answered == 1 })

        // 20 restarts, each between the wake and its drain.
        for restart in 1...20 {
            sf_pump_detach()
            let answers = sf_pump_begin_drain()
            #expect(!answers)
            sf_pump_end_drain(answers)
            sf_pump_attach(post, Int64(restart), 7)
            signal()
            #expect(reaches { $0.posted == Int64(2 + restart) })
        }
        sf_pump_end_drain(sf_pump_begin_drain())

        // The session ends while the thread waits. Work that comes after the next session's first drain and before it is attached is not
        // lost, although the thread has taken the signal.
        pause(20)
        sf_pump_detach()
        sf_pump_end_drain(sf_pump_begin_drain())
        let posted = stats.posted
        signal()
        pause(20)
        #expect(stats.posted == posted)
        sf_pump_attach(post, 100, 8)
        #expect(reaches { $0.posted == posted + 1 })
        sf_pump_end_drain(sf_pump_begin_drain())

        // The engine before ends after this one has attached: nothing happens. Then this one ends, and nothing is posted to it any more.
        sf_engine_ended(7)
        #expect(stats.state == Int32(SF_PUMP_WAITING.rawValue))
        sf_engine_ended(8)
        #expect(stats.state == Int32(SF_PUMP_NO_PORT.rawValue))
        signal()
        pause(20)
        #expect(stats.posted == posted + 1)
        sf_pump_attach(post, 101, 9)
        #expect(reaches { $0.posted == posted + 2 })
        sf_pump_end_drain(sf_pump_begin_drain())

        // The isolate is gone without a word: the post fails and the thread rests, it does not spin.
        isolateIsAlive = false
        signal()
        #expect(reaches { $0.failed == 1 })
        pause(50)
        #expect(stats.failed == 1)
        #expect(stats.extra == 0)
    }
}
