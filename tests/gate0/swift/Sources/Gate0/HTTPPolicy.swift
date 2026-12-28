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

private func checkHTTPPolicy(_ port: Int32) async throws -> Bool {
    let origin = URL(string: "http://127.0.0.1:\(port)/policy-redirect")!
    let target = URL(string: "http://localhost:\(port)/policy-target")!
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 3
    let plain = URLSession(configuration: configuration)
    defer { plain.finishTasksAndInvalidate() }

    // Prove the other host can be reached before testing the veto.
    let (_, control) = try await plain.data(from: target)
    guard (control as? HTTPURLResponse)?.statusCode == 200 else { return false }

    var request = URLRequest(url: origin, timeoutInterval: 3)
    request.setValue("Bearer test-only", forHTTPHeaderField: "Authorization")
    let asyncSessionVeto = AsyncRedirectVeto()
    let asyncSession = URLSession(configuration: configuration, delegate: asyncSessionVeto, delegateQueue: nil)
    defer { asyncSession.finishTasksAndInvalidate() }

    let (_, sessionResponse) = try await asyncSession.data(for: request)
    let asyncTaskVeto = AsyncRedirectVeto()
    let (_, taskResponse) = try await plain.data(for: request, delegate: asyncTaskVeto)
    let callbackVeto = CallbackRedirectVeto()
    let (_, callbackResponse) = try await plain.data(for: request, delegate: callbackVeto)
    let bytesVeto = AsyncRedirectVeto()
    let (bytes, bytesResponse) = try await plain.bytes(for: request, delegate: bytesVeto)
    var body = Data()
    for try await byte in bytes { body.append(byte) }

    let responseVeto = AsyncResponseVeto()
    do {
        _ = try await plain.bytes(from: URL(string: "http://127.0.0.1:\(port)/policy-response")!, delegate: responseVeto)
        return false
    } catch let error as URLError where error.code == .cancelled {
        // A refused response must fail before handing bytes to the caller.
    }

    let responses = [sessionResponse, taskResponse, callbackResponse, bytesResponse]
    let decisions = [asyncSessionVeto.called, asyncTaskVeto.called, callbackVeto.called, bytesVeto.called, responseVeto.called]
    return responses.allSatisfy { ($0 as? HTTPURLResponse)?.statusCode == 302 }
        && decisions.allSatisfy { $0.get() == 1 } && body == Data("moved".utf8)
}

/// A positive port starts the check. Zero reads its result while Dart serves the requests.
@_cdecl("gate0_http_policy")
public func gate0HTTPPolicy(_ port: Int32) -> Int32 {
    guard port > 0 else { return httpPolicyResult.get() }
    httpPolicyResult.set(0)
    Task.detached {
        do {
            httpPolicyResult.set(try await checkHTTPPolicy(port) ? 1 : -1)
        } catch {
            NSLog("Gate0 HTTP policy check failed with URL error %d", (error as? URLError)?.errorCode ?? 0)
            httpPolicyResult.set(-1)
        }
    }
    return 0
}
#endif
