#if os(Android)
import Foundation

private final class PolicyResult: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Int32 = 0
    func set(_ result: Int32) { lock.withLock { self.result = result } }
    func get() -> Int32 { lock.withLock { result } }
}

private let httpPolicyResult = PolicyResult()

private final class AsyncRedirectVeto: NSObject, URLSessionTaskDelegate, Sendable {
    let called = PolicyResult()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        called.set(response.statusCode == 302 && request.url?.host == "localhost" ? 1 : -1)
        return nil
    }
}

private final class CallbackRedirectVeto: NSObject, URLSessionTaskDelegate, Sendable {
    let called = PolicyResult()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { request }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        called.set(response.statusCode == 302 && request.url?.host == "localhost" ? 1 : -1)
        completionHandler(nil)
    }
}

private final class AsyncResponseVeto: NSObject, URLSessionDataDelegate, Sendable {
    let called = PolicyResult()

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async
        -> URLSession.ResponseDisposition {
        called.set((response as? HTTPURLResponse)?.statusCode == 200 ? 1 : -1)
        return .cancel
    }
}

private final class PermitRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    let called = PolicyResult()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        called.set(request.value(forHTTPHeaderField: "Authorization") == nil ? 1 : -1)
        // Reintroduce the original headers. The transport must still protect the other origin.
        var replacement = request
        replacement.setValue("Bearer test-only", forHTTPHeaderField: "Authorization")
        return replacement
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    let bytes = PolicyResult()
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData count: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesSent == totalBytesExpectedToSend { bytes.set(Int32(clamping: totalBytesSent)) }
    }
}

private final class RefusedTasks: NSObject, URLSessionTaskDelegate, Sendable {
    private let replies = AsyncStream<(Int, URLError.Code?)>.makeStream()

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        replies.continuation.yield((task.taskIdentifier, (error as? URLError)?.code))
    }

    func check(_ session: URLSession, at address: URL) async -> Bool {
        defer { replies.continuation.finish() }
        // Both creations fail locally before either delegate callback can run.
        var invalid = URLRequest(url: address)
        invalid.httpBody = Data([1])
        let download = session.downloadTask(with: invalid)
        let upload = session.uploadTask(with: URLRequest(url: address), from: Data([2]))
        let a = download.taskIdentifier, b = upload.taskIdentifier
        guard a < 0, b < 0, a != b else { return false }
        var pending: [Int: URLError.Code] = [a: .unsupportedURL, b: .cancelled]
        download.resume()
        upload.cancel()
        for await (id, code) in replies.stream {
            guard let expected = pending.removeValue(forKey: id), code == expected else { return false }
            if pending.isEmpty { return true }
        }
        return false
    }
}

private func taskIDs(_ session: URLSession) async -> [Int] {
    await withCheckedContinuation { next in
        session.getAllTasks { next.resume(returning: $0.map(\.taskIdentifier)) }
    }
}

private func checkHTTPPolicy(_ port: Int32, backgroundOnly: Bool) async -> Int32 {
    let base = "http://127.0.0.1:\(port)"
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 3
    let plain = URLSession(configuration: configuration)
    defer { plain.finishTasksAndInvalidate() }
    func request(_ name: String, header: Bool = true) -> URLRequest {
        var r = URLRequest(url: URL(string: "\(base)/policy-redirect?case=\(name)")!, timeoutInterval: 3)
        if header { r.setValue("Bearer test-only", forHTTPHeaderField: "Authorization") }
        return r
    }
    var mask: Int32 = 0
    func check(_ bit: Int32, _ run: () async throws -> Bool) async {
        if backgroundOnly && bit < 13 { return }
        if (try? await run()) != true { mask |= 1 << bit }
    }
    func status(_ result: (Data, URLResponse)) -> Int? { (result.1 as? HTTPURLResponse)?.statusCode }
    await check(0) {
        try await status(plain.data(from: URL(string: "http://localhost:\(port)/policy-target?case=control")!)) == 200
    }
    await check(1) {
        let veto = AsyncRedirectVeto()
        let session = URLSession(configuration: configuration, delegate: veto, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await status(session.data(for: request("session"))) == 302 && veto.called.get() == 1
    }
    await check(2) {
        let veto = AsyncRedirectVeto()
        return try await status(plain.data(for: request("task"), delegate: veto)) == 302 && veto.called.get() == 1
    }
    await check(3) {
        let veto = CallbackRedirectVeto()
        return try await status(plain.data(for: request("callback"), delegate: veto)) == 302 && veto.called.get() == 1
    }
    await check(4) {
        let veto = AsyncRedirectVeto()
        let (bytes, response) = try await plain.bytes(for: request("bytes"), delegate: veto)
        var body = Data()
        for try await byte in bytes { body.append(byte) }
        return (response as? HTTPURLResponse)?.statusCode == 302 && veto.called.get() == 1 && body == Data("moved".utf8)
    }
    await check(5) {
        let veto = AsyncResponseVeto()
        do {
            _ = try await plain.bytes(from: URL(string: "\(base)/policy-response")!, delegate: veto)
            return false
        } catch let error as URLError where error.code == .cancelled { return veto.called.get() == 1 }
    }
    await check(6) {
        let permit = PermitRedirect()
        return try await status(plain.data(for: request("permit"), delegate: permit)) == 200 && permit.called.get() == 1
    }
    await check(7) { try await status(plain.data(for: request("plain"))) == 200 }
    await check(8) { try await status(URLSession.shared.data(for: request("shared"))) == 200 }
    await check(9) {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpAdditionalHeaders = ["aUtHoRiZaTiOn": "Bearer test-only"]
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        return try await status(session.data(for: request("configured", header: false))) == 200
    }
    await check(10) { try await status(plain.data(for: request("same"))) == 200 }
    let body = Data(repeating: UInt8(ascii: "u"), count: 524_288)
    func uploadRequest(_ name: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "\(base)/policy-upload?case=\(name)")!)
        request.httpMethod = "POST"
        return request
    }

    await check(11) {
        let progress = UploadProgress()
        let (data, response) = try await plain.upload(for: uploadRequest("upload"), from: body, delegate: progress)
        return (response as? HTTPURLResponse)?.statusCode == 200 &&
            String(decoding: data, as: UTF8.self) == String(body.count) && progress.bytes.get() == body.count
    }

    await check(12) {
        let socket = plain.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/policy-socket?case=websocket")!)
        let _: URLSessionWebSocketTask = socket
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        try await socket.send(.string("stream 你"))
        guard case .string("stream 你") = try await socket.receive() else { return false }
        return true
    }

    await check(13) {
        let settings = URLSessionConfiguration.background(withIdentifier: "gate0-download-" + UUID().uuidString)
        let address = URL(string: "\(base)/policy-download?case=background-download")!
        let refused = RefusedTasks()
        let first = URLSession(configuration: settings, delegate: refused, delegateQueue: nil)
        guard await refused.check(first, at: address) else {
            first.invalidateAndCancel()
            return false
        }
        let task = first.downloadTask(with: address)
        let id = task.taskIdentifier
        let listed = await taskIDs(first)
        guard id > 0 && task.state == .suspended && listed == [id] else {
            first.invalidateAndCancel()
            return false
        }
        task.cancel()
        let (saved, response) = try await first.download(from: address)
        defer {
            try? FileManager.default.removeItem(at: saved)
            first.finishTasksAndInvalidate()
        }
        let data = try Data(contentsOf: saved)
        return (response as? HTTPURLResponse)?.statusCode == 200 && data == Data("downloaded by WorkManager".utf8)
    }

    await check(14) {
        let settings = URLSessionConfiguration.background(withIdentifier: "gate0-upload-" + UUID().uuidString)
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let progress = UploadProgress()
        let (data, response) = try await session.upload(for: uploadRequest("background-upload"), fromFile: file, delegate: progress)
        return (response as? HTTPURLResponse)?.statusCode == 200 &&
            String(decoding: data, as: UTF8.self) == String(body.count) && progress.bytes.get() == body.count
    }
    return mask == 0 ? 1 : -mask
}

/// A negative port selects just the WorkManager transfers. A positive port
/// starts all checks. Zero polls while Dart serves the loopback requests.
@_cdecl("gate0_http_policy")
public func gate0HTTPPolicy(_ port: Int32) -> Int32 {
    guard port != 0 else { return httpPolicyResult.get() }
    guard (1...65535).contains(port.magnitude) else { return -1 }
    httpPolicyResult.set(0)
    Task.detached { httpPolicyResult.set(await checkHTTPPolicy(abs(port), backgroundOnly: port < 0)) }
    return 0
}
#endif
