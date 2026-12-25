import CHost
import FlutterBackend
import Foundation
import _SwiftUICore
@preconcurrency import Combine

/// Five kinds of work that end on the main actor. Each result has a time when it was due; `late` is how long after it the main actor got it.
@MainActor enum Sources {
    struct Result: Codable { var count = 0, late = 0.0, errors = 0 }
    static var results: [String: Result] = [:]
    static var tapTimer: Double?
    static var stray = 0
    private static var run = 0
    private static var timer: Timer?
    private static var publisher: AnyCancellable?

    /// Everything that was ever asked for, with its own number, also in sessions that have ended: how often did it come?
    struct Ledger: Codable { var asked = 0, came = 0, twice = 0, errors = 0 }
    static var ledger: [String: Ledger] { open.mapValues { times in
        Ledger(asked: times.count, came: times.count { $0 > 0 }, twice: times.count { $0 > 1 })
    }.merging(errors.mapValues { Ledger(errors: $0) }) { Ledger(asked: $0.asked, came: $0.came, twice: $0.twice, errors: $1.errors) } }
    private static var open: [String: [Int]] = [:], errors: [String: Int] = [:]
    /// GATE_CONTROL=drop: the fifth web answer is thrown away. The ledger must see that.
    private static let dropped = ProcessInfo.processInfo.environment["GATE_CONTROL"] == "drop" ? 5 : -1

    private static func ask(_ name: String) -> Int {
        open[name, default: []].append(0)
        return open[name]!.count - 1
    }

    private static func record(_ name: String, run: Int, due: Double, number: Int? = nil, isError: Bool = false) {
        if let number {
            if name == "http", number == dropped { return }
            open[name]![number] += 1
            if isError { errors[name, default: 0] += 1 }
        }
        guard run == self.run else { return }
        var result = results[name] ?? Result()
        result.count += 1
        result.late = max(result.late, sf_monotonic_time() - due)
        if isError { result.errors += 1 }
        results[name] = result
    }

    /// `count` results of each kind, one every `interval` seconds. `port`: a local server that answers "ok", 0 for none.
    static func start(count: Int, interval: Double, port: Int32) {
        stop()
        results = [:]
        let run = run, start = sf_monotonic_time()
        for index in 1...count {
            let due = start + interval * Double(index)
            let block = ask("queue")
            DispatchQueue.main.asyncAfter(deadline: .now() + interval * Double(index)) {
                MainActor.assumeIsolated { record("queue", run: run, due: due, number: block) }
            }
            if port > 0 {
                let number = ask("http")
                DispatchQueue.global().asyncAfter(deadline: .now() + interval * Double(index)) { request(port, run: run, number: number) }
            }
        }
        let steps = (1...count).map { _ in ask("task") }
        Task { @MainActor in
            for index in 1...count {
                let due = start + interval * Double(index)
                try? await Task.sleep(for: .seconds(max(0, due - sf_monotonic_time())))
                record("task", run: run, due: due, number: steps[index - 1])
            }
        }
        var scheduled = 0, published = 0
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { timer in
            MainActor.assumeIsolated {
                scheduled += 1
                record("timer", run: run, due: start + interval * Double(scheduled))
                if scheduled == count { self.timer?.invalidate() }
            }
        }
        publisher = Timer.publish(every: interval, on: .main, in: .common).autoconnect().prefix(count).sink { _ in
            MainActor.assumeIsolated {
                published += 1
                record("publisher", run: run, due: start + interval * Double(published))
            }
        }
    }

    /// Due when the answer has arrived on the session's own thread.
    private nonisolated static func request(_ port: Int32, run: Int, number: Int) {
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(port)/")!) { data, _, _ in
            let due = sf_monotonic_time(), isError = data != Data("ok".utf8)
            DispatchQueue.main.async { MainActor.assumeIsolated { record("http", run: run, due: due, number: number, isError: isError) } }
        }.resume()
    }

    static func stop() {
        run += 1
        timer?.invalidate()
        timer = nil
        publisher = nil
    }

    /// One second after the tap; `tapTimer` is how late it was.
    static func startTapTimer() {
        tapTimer = nil
        let due = sf_monotonic_time() + 1
        Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { _ in MainActor.assumeIsolated { tapTimer = sf_monotonic_time() - due } }
    }

    /// Work from other threads, now and for 100 ms.
    static func disturb() {
        for index in 0..<20 {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.005 * Double(index)) {
                DispatchQueue.main.async { MainActor.assumeIsolated { stray += 1 } }
            }
        }
    }
}
