import CHost
import Foundation
import Testing

nonisolated(unsafe) private var isolateIsAlive = true

/// The wake-up thread, with a pipe in place of the main queue's handle. One test: there is one pump per process.
@Suite struct PumpTests {
    private var stats: sf_pump_stats { var stats = sf_pump_stats(); sf_pump_read_stats(&stats); return stats }

    /// Waits for the other thread, at most 2 seconds.
    private func reaches(_ condition: (sf_pump_stats) -> Bool) -> Bool {
        for _ in 0..<2000 {
            if condition(stats) { return true }
            usleep(1000)
        }
        return false
    }

    @Test func oneWakeAtATimeAcrossRestarts() {
        var pipes: [Int32] = [0, 0]
        #expect(pipe(&pipes) == 0)
        let output = pipes[1]
        func signal() { var value: UInt64 = 1; _ = write(output, &value, 8) }
        let post: sf_post_fn = { _, _ in isolateIsAlive }

        // Work before a session: nothing is posted.
        sf_pump_start(Int(pipes[0]))
        signal()
        usleep(20_000)
        #expect(stats.posted == 0)

        // The first drain answers no wake. After it the pump waits, once.
        #expect(!sf_pump_begin_drain())
        sf_pump_end_drain(false)
        sf_pump_attach(post, 1)
        usleep(20_000)
        #expect(stats.posted == 0, "the first drain took the signal")

        // The handle stays readable while Dart is slow: still one wake.
        signal(); signal()
        #expect(reaches { $0.posted == 1 })
        usleep(20_000)
        #expect(stats.posted == 1)
        #expect(stats.state == Int32(SF_PUMP_OUTSTANDING.rawValue))

        // A drain that began before the wake must not answer it.
        sf_pump_end_drain(false)
        #expect(stats.outstanding == 1)

        // Two signals, one read each: the second one wakes again after the answer.
        sf_pump_end_drain(sf_pump_begin_drain())
        #expect(reaches { $0.posted == 2 && $0.answered == 1 })

        // 20 restarts, each between the wake and its drain.
        for restart in 1...20 {
            sf_pump_detach()
            let answers = sf_pump_begin_drain()
            #expect(!answers)
            sf_pump_end_drain(answers)
            sf_pump_attach(post, Int64(restart))
            signal()
            #expect(reaches { $0.posted == Int64(2 + restart) })
        }
        sf_pump_end_drain(sf_pump_begin_drain())

        // The isolate is gone without a word: the post fails and the thread rests, it does not spin.
        isolateIsAlive = false
        signal()
        #expect(reaches { $0.failed == 1 })
        usleep(50_000)
        #expect(stats.failed == 1)
        #expect(stats.max_outstanding == 1)
    }
}
