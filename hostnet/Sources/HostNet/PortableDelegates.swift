#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

// FoundationNetworking calls the completion-handler requirements. The refinements pick a
// different default witness for each, while a delegate's own completion implementation still wins.
public protocol URLSessionDelegate: FoundationNetworking.URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
}

extension URLSessionDelegate {
    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) { (.performDefaultHandling, nil) }

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        Task {
            let (disposition, credential) = await urlSession(session, didReceive: challenge)
            completionHandler(disposition, credential)
        }
    }
}

public protocol URLSessionTaskDelegate: URLSessionDelegate, FoundationNetworking.URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest?
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    func urlSession(_ session: URLSession, task: URLSessionTask, willBeginDelayedRequest request: URLRequest) async
        -> (URLSession.DelayedRequestDisposition, URLRequest?)
    func urlSession(_ session: URLSession, needNewBodyStreamForTask task: URLSessionTask) async -> InputStream?
}

extension URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? { request }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        Task { completionHandler(await urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request)) }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await withCheckedContinuation { result in
            (session.delegate ?? self).urlSession(session, didReceive: challenge) { disposition, credential in
                result.resume(returning: (disposition, credential))
            }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        Task {
            let (disposition, credential) = await urlSession(session, task: task, didReceive: challenge)
            completionHandler(disposition, credential)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willBeginDelayedRequest request: URLRequest) async
        -> (URLSession.DelayedRequestDisposition, URLRequest?) { (.continueLoading, nil) }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willBeginDelayedRequest request: URLRequest,
                           completionHandler: @escaping @Sendable (URLSession.DelayedRequestDisposition, URLRequest?) -> Void) {
        Task {
            let (disposition, replacement) = await urlSession(session, task: task, willBeginDelayedRequest: request)
            completionHandler(disposition, replacement)
        }
    }

    public func urlSession(_ session: URLSession, needNewBodyStreamForTask task: URLSessionTask) async -> InputStream? { nil }

    public func urlSession(_ session: URLSession, task: URLSessionTask, needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void) {
        Task { completionHandler(await urlSession(session, needNewBodyStreamForTask: task)) }
    }
}

public protocol URLSessionDataDelegate: URLSessionTaskDelegate, FoundationNetworking.URLSessionDataDelegate {
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async
        -> URLSession.ResponseDisposition
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse) async
        -> CachedURLResponse?
}

extension URLSessionDataDelegate {
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async
        -> URLSession.ResponseDisposition { .allow }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        Task {
            let decision = portableResponseDisposition(await urlSession(session, dataTask: dataTask, didReceive: response))
            completionHandler(decision)
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse) async
        -> CachedURLResponse? { proposedResponse }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                           completionHandler: @escaping @Sendable (CachedURLResponse?) -> Void) {
        Task { completionHandler(await urlSession(session, dataTask: dataTask, willCacheResponse: proposedResponse)) }
    }
}

public protocol URLSessionDownloadDelegate: URLSessionTaskDelegate, FoundationNetworking.URLSessionDownloadDelegate {}
public protocol URLSessionWebSocketDelegate: URLSessionTaskDelegate, FoundationNetworking.URLSessionWebSocketDelegate {}

func portableResponseDisposition(_ disposition: URLSession.ResponseDisposition) -> URLSession.ResponseDisposition {
    switch disposition {
    case .allow, .cancel:
        return disposition
    default:
        NSLog("URLSession does not support converting a data task into a download or stream here")
        return .cancel
    }
}

// The corelibs async entry points can skip a task-specific redirect delegate.
// Install it on the transport session, where the same request reliably asks it.
// Calls without a delegate keep the original session and its connection pool.
extension URLSession {
    private func withPolicy<Value>(_ policy: URLSessionTaskDelegate?,
                                   _ send: (URLSession) async throws -> Value) async rethrows -> Value {
        guard let policy else { return try await send(self) }
        let transport = URLSession(configuration: configuration, delegate: policy, delegateQueue: delegateQueue)
        defer { transport.finishTasksAndInvalidate() }
        return try await send(transport)
    }

    public func data(for request: URLRequest, delegate: URLSessionTaskDelegate?) async throws -> (Data, URLResponse) {
        try await withPolicy(delegate) { try await $0.data(for: request) }
    }

    public func data(from url: URL, delegate: URLSessionTaskDelegate?) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url), delegate: delegate)
    }

    public func upload(for request: URLRequest, from data: Data, delegate: URLSessionTaskDelegate?) async throws -> (Data, URLResponse) {
        try await withPolicy(delegate) { try await $0.upload(for: request, from: data) }
    }

    public func upload(for request: URLRequest, fromFile file: URL, delegate: URLSessionTaskDelegate?) async throws -> (Data, URLResponse) {
        try await withPolicy(delegate) { try await $0.upload(for: request, fromFile: file) }
    }

    public func download(for request: URLRequest, delegate: URLSessionTaskDelegate?) async throws -> (URL, URLResponse) {
        try await withPolicy(delegate) { try await $0.download(for: request) }
    }

    public func download(from url: URL, delegate: URLSessionTaskDelegate?) async throws -> (URL, URLResponse) {
        try await download(for: URLRequest(url: url), delegate: delegate)
    }
}
#endif
