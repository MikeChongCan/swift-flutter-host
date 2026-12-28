#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

/// Keep Foundation's transport and task types. Even a session with no app
/// delegate must get a chance to remove credentials before another hop.
public final class URLSession: FoundationNetworking.URLSession, @unchecked Sendable {
    private static let instance = URLSession(configuration: .default)
    public override class var shared: URLSession { instance }

    var policy: URLSessionDelegate? { (delegate as? Forwarder)?.delegate }
    private let authorization: String?

    public convenience init(configuration: URLSessionConfiguration, delegate: URLSessionDelegate? = nil,
                            delegateQueue: OperationQueue? = nil) {
        self.init(configuration: configuration, delegate: delegate, delegateQueue: delegateQueue, stream: nil)
    }

    init(configuration: URLSessionConfiguration, delegate: URLSessionDelegate?, delegateQueue: OperationQueue?, stream: ByteStream?) {
        // The runtime merges additional headers again on every hop. Move the
        // default onto the first request only and leave the caller's copy intact.
        let settings = configuration.copy() as! URLSessionConfiguration
        let headers = settings.httpAdditionalHeaders ?? [:]
        let keys = headers.keys.filter { ($0 as? String)?.lowercased() == "authorization" }
        authorization = keys.first.flatMap { headers[$0] as? String }
        for key in keys { settings.httpAdditionalHeaders?.removeValue(forKey: key) }
        super.init(configuration: settings, delegate: Forwarder(stream: stream, delegate: delegate), delegateQueue: delegateQueue)
    }

    static func redirect(_ request: URLRequest, from source: URL?) -> URLRequest {
        func port(_ url: URL) -> Int? {
            url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        }
        if let source, let next = request.url, let host = source.host, let scheme = source.scheme,
           host.lowercased() == next.host?.lowercased(), scheme.lowercased() == next.scheme?.lowercased(),
           port(source) == port(next) { return request }
        var clean = request
        clean.setValue(nil, forHTTPHeaderField: "Authorization")
        return clean
    }

    func initial(_ request: URLRequest) -> URLRequest {
        guard let authorization, request.value(forHTTPHeaderField: "Authorization") == nil else { return request }
        var first = request
        first.setValue(authorization, forHTTPHeaderField: "Authorization")
        return first
    }

    // A task-only delegate can be skipped by corelibs on redirect. Make it
    // the session policy for this request instead.
    private func withPolicy<Value>(_ policy: URLSessionTaskDelegate?,
                                   _ send: (FoundationNetworking.URLSession) async throws -> Value) async rethrows -> Value {
        guard let policy else { return try await send(self) }
        let transport = URLSession(configuration: configuration, delegate: policy, delegateQueue: delegateQueue)
        defer { transport.finishTasksAndInvalidate() }
        return try await send(transport)
    }

    public func data(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await withPolicy(delegate) { try await $0.data(for: initial(request)) }
    }

    public func data(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url), delegate: delegate)
    }

    public func upload(for request: URLRequest, from data: Data, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await withPolicy(delegate) { try await $0.upload(for: initial(request), from: data) }
    }

    public func upload(for request: URLRequest, fromFile file: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await withPolicy(delegate) { try await $0.upload(for: initial(request), fromFile: file) }
    }

    public func download(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
        try await withPolicy(delegate) { try await $0.download(for: initial(request)) }
    }

    public func download(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
        try await download(for: URLRequest(url: url), delegate: delegate)
    }

    public override func finishTasksAndInvalidate() { if self !== Self.instance { super.finishTasksAndInvalidate() } }
    public override func invalidateAndCancel() { if self !== Self.instance { super.invalidateAndCancel() } }

    public override func dataTask(with request: URLRequest) -> URLSessionDataTask {
        super.dataTask(with: initial(request))
    }

    public override func dataTask(with url: URL) -> URLSessionDataTask {
        super.dataTask(with: initial(URLRequest(url: url)))
    }

    public override func dataTask(with request: URLRequest, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        super.dataTask(with: initial(request), completionHandler: completionHandler)
    }

    public override func dataTask(with url: URL, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        super.dataTask(with: initial(URLRequest(url: url)), completionHandler: completionHandler)
    }

    public override func downloadTask(with request: URLRequest) -> URLSessionDownloadTask {
        super.downloadTask(with: initial(request))
    }

    public override func downloadTask(with url: URL) -> URLSessionDownloadTask {
        super.downloadTask(with: initial(URLRequest(url: url)))
    }

    public override func downloadTask(with request: URLRequest, completionHandler: @escaping @Sendable (URL?, URLResponse?, Error?) -> Void) -> URLSessionDownloadTask {
        super.downloadTask(with: initial(request), completionHandler: completionHandler)
    }

    public override func downloadTask(with url: URL, completionHandler: @escaping @Sendable (URL?, URLResponse?, Error?) -> Void) -> URLSessionDownloadTask {
        super.downloadTask(with: initial(URLRequest(url: url)), completionHandler: completionHandler)
    }

    public override func uploadTask(with request: URLRequest, fromFile file: URL) -> URLSessionUploadTask {
        super.uploadTask(with: initial(request), fromFile: file)
    }

    public override func uploadTask(with request: URLRequest, fromFile file: URL, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
        super.uploadTask(with: initial(request), fromFile: file, completionHandler: completionHandler)
    }

    public override func uploadTask(with request: URLRequest, from body: Data) -> URLSessionUploadTask {
        super.uploadTask(with: initial(request), from: body)
    }

    public override func uploadTask(with request: URLRequest, from body: Data?, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
        super.uploadTask(with: initial(request), from: body, completionHandler: completionHandler)
    }

    public override func uploadTask(withStreamedRequest request: URLRequest) -> URLSessionUploadTask {
        super.uploadTask(withStreamedRequest: initial(request))
    }
}
#endif
