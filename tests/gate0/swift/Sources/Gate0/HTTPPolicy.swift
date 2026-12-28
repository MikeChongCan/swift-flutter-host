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

private func checkHTTPPolicy(_ port: Int32) async -> Int32 {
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
    return mask == 0 ? 1 : -mask
}

/// A positive port starts the check. Zero reads its result while Dart serves the requests.
@_cdecl("gate0_http_policy")
public func gate0HTTPPolicy(_ port: Int32) -> Int32 {
    guard port > 0 else { return httpPolicyResult.get() }
    httpPolicyResult.set(0)
    Task.detached { httpPolicyResult.set(await checkHTTPPolicy(port)) }
    return 0
}
#endif
