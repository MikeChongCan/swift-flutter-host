#if os(Android) || os(Linux)
import Foundation
import FoundationNetworking
import CPinnedHTTPS
@_exported import ServerTrust

public typealias URLRequest = FoundationNetworking.URLRequest
public typealias HTTPURLResponse = FoundationNetworking.HTTPURLResponse
public let NSURLAuthenticationMethodServerTrust = "NSURLAuthenticationMethodServerTrust"

public struct URLProtectionSpace: Sendable {
    public let host: String
    public let port: Int
    public let serverTrust: SecTrust?
    public var authenticationMethod: String { NSURLAuthenticationMethodServerTrust }
}

public struct URLAuthenticationChallenge: Sendable {
    public let protectionSpace: URLProtectionSpace
}

public struct URLCredential: Sendable {
    fileprivate let trust: SecTrust
    public init(trust: SecTrust) { self.trust = trust }
}

public protocol URLSessionDelegate: AnyObject, Sendable {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
}

public protocol URLSessionTaskDelegate: URLSessionDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest?
}

public struct URLSessionTask: Sendable {
    public let originalRequest: URLRequest
}

/// An isolated API for ephemeral, pinned requests. It deliberately has no
/// unpinned superclass, default trust path, cookie jar or connection pool.
public final class URLSession: Sendable {
    public enum AuthChallengeDisposition: Sendable {
        case useCredential, performDefaultHandling, cancelAuthenticationChallenge, rejectProtectionSpace
    }
    public enum Configuration: Sendable { case ephemeral }

    private let delegate: any URLSessionDelegate
    private let closed = NSLock()
    nonisolated(unsafe) private var finished = false

    public init(configuration: Configuration, delegate: any URLSessionDelegate, delegateQueue: Never? = nil) {
        self.delegate = delegate
    }

    public func finishTasksAndInvalidate() { closed.withLock { finished = true } }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard !closed.withLock({ finished }) else { throw URLError(.cancelled) }
        guard let url = request.url, let host = url.host, !host.isEmpty, url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, request.httpBodyStream == nil,
              request.timeoutInterval.isFinite, request.timeoutInterval > 0 else { throw URLError(.badURL) }
        let method = request.httpMethod ?? "GET"
        guard ["GET", "POST", "PUT", "DELETE", "PATCH"].contains(method) else { throw URLError(.unsupportedURL) }
        let headers = try (request.allHTTPHeaderFields ?? [:]).map { name, value in
            guard !name.isEmpty, name.utf8.allSatisfy({ $0 > 32 && $0 < 127 && $0 != 58 }),
                  value.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }),
                  !["host", "content-length", "transfer-encoding"].contains(name.lowercased()) else {
                throw URLError(.badURL)
            }
            return "\(name): \(value)"
        }.joined(separator: "\n")
        let transfer = Transfer()
        let timeout = min(request.timeoutInterval, 86400)
        let status = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [delegate] in
                    let code = transfer.run(request.httpBody, url: url, method: method, headers: headers, timeout: timeout) { trust in
                        let space = URLProtectionSpace(host: host, port: url.port ?? 443, serverTrust: trust)
                        let (decision, credential) = await delegate.urlSession(self, didReceive: .init(protectionSpace: space))
                        return decision == .useCredential && credential?.trust === trust
                    }
                    continuation.resume(returning: code)
                }
            }
        } onCancel: { transfer.cancel() }
        try Task.checkCancellation()
        guard status > 0, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                        headerFields: transfer.headers) else {
            throw URLError(transfer.refused ? .serverCertificateUntrusted : .secureConnectionFailed)
        }
        if (300..<400).contains(status), let location = response.value(forHTTPHeaderField: "Location"),
           let target = URL(string: location, relativeTo: url)?.absoluteURL {
            guard let policy = delegate as? any URLSessionTaskDelegate,
                  await policy.urlSession(self, task: .init(originalRequest: request), willPerformHTTPRedirection: response,
                                          newRequest: URLRequest(url: target)) == nil else {
                throw URLError(.httpTooManyRedirects)
            }
        }
        return (transfer.data, response)
    }
}
#endif
