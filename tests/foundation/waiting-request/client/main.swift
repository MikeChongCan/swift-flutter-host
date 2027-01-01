import Counts
import Foundation
import FoundationNetworking
import HostNet

func report(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

final class End: NSObject, HostNet.URLSessionDelegate, @unchecked Sendable {
    let ended = DispatchSemaphore(value: 0)
    func urlSession(_ session: HostNet.URLSession, didBecomeInvalidWithError error: Error?) {
        ended.signal()
    }
}

func finish(_ session: HostNet.URLSession, _ end: End) {
    session.finishTasksAndInvalidate()
    precondition(end.ended.wait(timeout: .now() + 10) == .success, "invalidation stalled")
}

// Three requests per batch. Let the third start the next batch before the
// other two necessarily finish. Wait for every body, including the last two.
func stress(_ url: URL, batches: Int) {
    let end = End(), all = DispatchGroup()
    let session = HostNet.URLSession(configuration: .ephemeral, delegate: end)
    for batch in 0..<batches {
        let next = DispatchSemaphore(value: 0)
        for index in 0..<3 {
            all.enter()
            session.dataTask(with: url) { data, response, error in
                guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200, data == Data("ok".utf8) else {
                    report("FAIL batch \(batch) \(index) \(String(describing: error))")
                    exit(1)
                }
                if index == 2 { next.signal() }
                all.leave()
            }.resume()
        }
        precondition(next.wait(timeout: .now() + 10) == .success, "stalled at batch \(batch)")
    }
    precondition(all.wait(timeout: .now() + 10) == .success, "unfinished requests")
    finish(session, end)
    report("stress \(batches * 3)")
}

var closed: Int32 = 0
var sessions: [String: (HostNet.URLSession, End)] = [:]
var tasks: [String: URLSessionDataTask] = [:]

report("ready \(has_http2())")
while let line = readLine() {
    let args = line.components(separatedBy: " ")
    let id = args[1]
    switch args[0] {
    case "start":
        let key = args[2]
        if sessions[key] == nil {
            let end = End()
            sessions[key] = (HostNet.URLSession(configuration: .ephemeral, delegate: end), end)
        }
        var request = URLRequest(url: URL(string: args[3])!)
        if args.count > 4 {
            request.httpMethod = "POST"
            request.httpBody = Data(repeating: 1, count: Int(args[4])!)
        }
        let task = sessions[key]!.0.dataTask(with: request) { data, response, error in
            let code = (error as NSError?)?.code ?? (response as? HTTPURLResponse)?.statusCode ?? 0
            report("\(id) \(code) \(data == Data("ok".utf8) ? 1 : 0)")
        }
        tasks[id] = task
        task.resume()
    case "cancel": tasks[id]!.cancel()
    case "pause": tasks[id]!.suspend()
    case "resume": tasks[id]!.resume()
    case "sample":
        var t = timespec()
        precondition(clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t) == 0)
        report("\(id) \(t.tv_sec * 1_000_000_000 + t.tv_nsec) \(live_sources())")
    case "close":
        tasks.removeAll()
        for (session, end) in sessions.values { finish(session, end) }
        closed += Int32(sessions.count)
        sessions.removeAll()
        report("\(id) \(created_sources()) \(wait_for_release(closed)) \(open_connections())")
    case "stress":
        closed += 1
        stress(URL(string: args[2])!, batches: Int(args[3])!)
    default: fatalError("Unknown command")
    }
}
