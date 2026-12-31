#if os(Android) || os(Linux)
import CHost
import Foundation
import HostNet

private let redirectCount = 600

private struct RedirectEvents: Sendable {
    var redirected = Set<Int>()
    var cancelled = Set<Int>()
    var invalidated = false
    var failures = 0
}

private final class RedirectRace: NSObject, HostNet.URLSessionDownloadDelegate, Sendable {
    let events = ForegroundHTTPState(RedirectEvents())

    func urlSession(_ session: HostNet.URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let id = Int(response.url?.lastPathComponent ?? "") ?? -1
        events.withValue {
            if !$0.redirected.insert(task.taskIdentifier).inserted || !(0..<redirectCount).contains(id)
                || response.statusCode != 302 || request.url?.path != "/target/\(id)"
                || (task is URLSessionDownloadTask) != id.isMultiple(of: 2) {
                $0.failures += 1
            }
        }

        // A third cancel before approval. The server checks those targets
        // separately. The rest race the answer or cancel shortly after it.
        let worker = DispatchQueue.global()
        switch id % 3 {
        case 0:
            let sent = DispatchSemaphore(value: 0)
            worker.async { task.cancel(); sent.signal() }
            if sent.wait(timeout: .now() + .seconds(1)) != .success {
                events.withValue { $0.failures += 1 }
            }
        case 1:
            worker.async { task.cancel() }
        default:
            worker.asyncAfter(deadline: .now() + .microseconds(Int.random(in: 1...800))) { task.cancel() }
        }
        completionHandler(request)
    }

    func urlSession(_ session: HostNet.URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        events.withValue { $0.failures += 1 }
    }

    func urlSession(_ session: HostNet.URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        events.withValue {
            if !$0.cancelled.insert(task.taskIdentifier).inserted || !$0.redirected.contains(task.taskIdentifier)
                || (error as? URLError)?.code != .cancelled || $0.invalidated {
                $0.failures += 1
            }
        }
    }

    func urlSession(_ session: HostNet.URLSession, didBecomeInvalidWithError error: Error?) {
        events.withValue {
            if $0.invalidated || error != nil || $0.cancelled.count != redirectCount { $0.failures += 1 }
            $0.invalidated = true
        }
    }

    func run(port: Int32) async -> Int32 {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        let session = HostNet.URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let deadline = ContinuousClock.now + .seconds(50)
        for id in 0..<redirectCount {
            // Keep the simultaneous socket count bounded on phones.
            while events.withValue({ id - $0.cancelled.count >= 48 }) && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(2))
            }
            guard ContinuousClock.now < deadline else { break }
            let url = URL(string: "http://127.0.0.1:\(port)/source/\(id)")!
            if id.isMultiple(of: 2) { session.downloadTask(with: url).resume() }
            else { session.dataTask(with: url).resume() }
        }
        session.finishTasksAndInvalidate()
        while !events.withValue({ $0.invalidated }) && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
        let result = events.withValue { $0 }
        if !result.invalidated { session.invalidateAndCancel() }
        sf_log("GATE redirect-race info redirects=\(result.redirected.count) cancellations=\(result.cancelled.count) invalidated=\(result.invalidated) errors=\(result.failures)")
        return result.invalidated && result.failures == 0 && result.cancelled.count == redirectCount
            && result.redirected == result.cancelled ? Int32(redirectCount) : -1
    }
}

private let redirectResult = ForegroundHTTPState<Int32>(-1)

/// Start with the loopback port. Poll with zero until all callbacks arrive.
@_cdecl("gate0_redirect_race")
public func gate0RedirectRace(_ port: Int32) -> Int32 {
    if port == 0 { return redirectResult.withValue { $0 } }
    guard (1...65_535).contains(port), redirectResult.withValue({ value in
        guard value != 0 else { return false }
        value = 0
        return true
    }) else { return -1 }
    Task.detached {
        let result = await RedirectRace().run(port: port)
        redirectResult.withValue { $0 = result }
    }
    return 0
}
#endif
