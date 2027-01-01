#if os(Android) || os(Linux)
import Foundation
import HostNet
#if os(Android)
import Android
#else
import Glibc
#endif

/// Both sides of the loopback connection use the same monotonic clock.
/// The process clock includes every thread, including libdispatch and curl.
/// For a thread in /proc/self/task, use the Linux per-thread scheduler clock
/// (CPUCLOCK_PERTHREAD_MASK | CPUCLOCK_SCHED) at the same precision.
@_cdecl("gate0_waiting_clock")
public func waitingClock(_ id: Int32) -> Int64 {
    let clock = id == 0 ? CLOCK_MONOTONIC : id == 1 ? CLOCK_PROCESS_CPUTIME_ID : (~id << 3) | 6
    var time = timespec()
    guard id >= 0, clock_gettime(clock, &time) == 0 else { return -1 }
    return Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec)
}

@_cdecl("gate0_waiting_request")
public func waitingRequest(_ port: Int32, _ count: Int32) {
    Task.detached {
        let session = HostNet.URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var received: Int64 = 0
        do {
            // Each request acknowledges the preceding response. The extra
            // request delivers the last timestamp without polling from Dart.
            for index in 0...count {
                let url = URL(string: "http://127.0.0.1:\(port)/waiting/\(index)")!
                var request = URLRequest(url: url, timeoutInterval: 12)
                request.setValue(String(received), forHTTPHeaderField: "X-Received-Ns")
                let result: (Data, URLResponse)
                if index == 1 {
                    request.httpMethod = "POST"
                    result = try await session.upload(for: request, from: Data(repeating: 1, count: 200_000))
                } else {
                    result = try await session.data(for: request)
                }
                received = waitingClock(0)
                guard (result.1 as? HTTPURLResponse)?.statusCode == 200, result.0 == Data("ok \(index)".utf8) else {
                    throw URLError(.badServerResponse)
                }
            }
        } catch {
            NSLog("GATE waiting-request info client %@", foregroundHTTPError(error))
        }
    }
}
#endif
