// Run against a loopback server that waits before sending a two-byte "ok".
// The first GET opens the connection. The next three requests reuse it.
import Foundation
import FoundationNetworking

let url = URL(string: CommandLine.arguments.dropFirst().first ?? "http://127.0.0.1:18099/x")!

func cpu() -> Double {
    var usage = rusage()
    precondition(getrusage(0, &usage) == 0)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

func measure(_ name: String, bytes: Int? = nil) -> Double {
    var request = URLRequest(url: url)
    if let bytes {
        request.httpMethod = "POST"
        request.httpBody = Data(count: bytes)
    }
    let done = DispatchSemaphore(value: 0)
    let start = DispatchTime.now(), before = cpu()
    URLSession.shared.dataTask(with: request) { data, response, error in
        guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200, data == Data("ok".utf8) else {
            print("FAIL", name, error as Any, response as Any)
            exit(1)
        }
        done.signal()
    }.resume()
    guard done.wait(timeout: .now() + 15) == .success else { print("FAIL", name, "stalled"); exit(1) }
    let seconds = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
    let percent = (cpu() - before) * 100 / seconds
    print(name, String(format: "%.3f s, cpu %.2f%% of a core", seconds, percent))
    return percent
}

let percentages = [measure("GET new"), measure("POST small", bytes: 200),
                   measure("POST large", bytes: 200_000), measure("GET reused")]
if percentages.contains(where: { $0 > 10 }) { exit(1) }
