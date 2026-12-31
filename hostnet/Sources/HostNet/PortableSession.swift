#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

/// Keep Foundation's transport and task types. Even a session with no app
/// delegate must get a chance to remove credentials before another hop.
public final class URLSession: FoundationNetworking.URLSession, @unchecked Sendable {
    private static let instance = URLSession(configuration: .default)
    public override class var shared: URLSession { instance }

    let policy: URLSessionDelegate?
    private let authorization: String?
    private let socketTasks = ExtraSessionTasks()
#if os(Android)
    let background: BackgroundSession?
#endif

    public convenience init(configuration: FoundationNetworking.URLSessionConfiguration, delegate: URLSessionDelegate? = nil,
                            delegateQueue: OperationQueue? = nil) {
        self.init(configuration: configuration, delegate: delegate, delegateQueue: delegateQueue, stream: nil)
    }

    init(configuration: FoundationNetworking.URLSessionConfiguration, delegate: URLSessionDelegate?, delegateQueue: OperationQueue?,
         stream: ByteStream?, reportsInvalidation: Bool = true) {
#if os(Android)
        background = configuration.identifier.map(BackgroundSession.init(identifier:))
#endif
        // The runtime merges additional headers again on every hop. Move the
        // default onto the first request only and leave the caller's copy intact.
        let settings = configuration.copy() as! FoundationNetworking.URLSessionConfiguration
#if os(Android)
        settings.identifier = configuration.identifier
#endif
        let headers = settings.httpAdditionalHeaders ?? [:]
        let keys = headers.keys.filter { ($0 as? String)?.lowercased() == "authorization" }
        authorization = keys.first.flatMap { headers[$0] as? String }
        for key in keys { settings.httpAdditionalHeaders?.removeValue(forKey: key) }
        self.policy = delegate
        super.init(configuration: settings, delegate: Forwarder(stream: stream, delegate: delegate, reportsInvalidation: reportsInvalidation),
                   delegateQueue: delegateQueue)
#if os(Android)
        background?.start(self)
#endif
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
#if os(Android)
        if background != nil {
            NSLog("Background URLSession supports downloads and file uploads")
            throw URLError(.unsupportedURL)
        }
#endif
        return try await withPolicy(delegate) { try await $0.data(for: initial(request)) }
    }

    public func data(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url), delegate: delegate)
    }

    public func upload(for request: URLRequest, from data: Data, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
#if os(Android)
        if background != nil {
            NSLog("Background URLSession upload requires a file")
            throw URLError(.unsupportedURL)
        }
#endif
        return try await foregroundUpload(request, delegate: delegate) {
            $0.uploadTask(with: $1, from: data, completionHandler: $2)
        }
    }

    public func upload(for request: URLRequest, fromFile file: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
#if os(Android)
        if let background {
            let answer = Later<(Data, URLResponse)>()
            let task = background.make(requestWithHeaders(request), file: file, uploading: true,
                                       completion: .data { data, response, error in
                if let error { answer.set(.failure(error)) }
                else if let data, let response { answer.set(.success((data, response))) }
                else { answer.set(.failure(URLError(.badServerResponse))) }
            })
            task.delegate = delegate
            return try await answer.get(from: task)
        }
#endif
        _ = try foregroundUploadFileSize(file)
        return try await foregroundUpload(request, delegate: delegate) {
            $0.uploadTask(with: $1, fromFile: file, completionHandler: $2)
        }
    }

    public func download(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
#if os(Android)
        if let background {
            let answer = Later<(URL, URLResponse)>()
            let task = background.make(requestWithHeaders(request), file: nil, uploading: false,
                                       completion: .file { file, response, error in
                if let error { answer.set(.failure(error)) }
                else if let file, let response {
                    answer.set(Result {
                        // Delivery already owns a private copy. Transfer it to the
                        // caller instead of duplicating a large download again.
                        let saved = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        try FileManager.default.moveItem(at: file, to: saved)
                        return (saved, response)
                    })
                } else { answer.set(.failure(URLError(.badServerResponse))) }
            })
            task.delegate = delegate
            return try await answer.get(from: task)
        }
#endif
        return try await withPolicy(delegate) { try await $0.download(for: initial(request)) }
    }

    public func download(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
        try await download(for: URLRequest(url: url), delegate: delegate)
    }

    public override func finishTasksAndInvalidate() {
        guard self !== Self.instance else { return }
#if os(Android)
        background?.invalidate(cancel: false)
#endif
        _ = socketTasks.close()
        super.finishTasksAndInvalidate()
    }

    public override func invalidateAndCancel() {
        guard self !== Self.instance else { return }
        (delegate as? Forwarder)?.cancelResponses()
#if os(Android)
        background?.invalidate(cancel: true)
#endif
        for task in socketTasks.close() { task.cancel() }
        super.invalidateAndCancel()
    }

    public override func getAllTasks(completionHandler: @escaping @Sendable ([URLSessionTask]) -> Void) {
#if os(Android)
        if let background { return background.enumerate(completionHandler) }
#endif
        super.getAllTasks { [self] tasks in completionHandler(tasks + socketTasks.active) }
    }

    func transportInvalidated(_ error: Error?) {
#if os(Android)
        if background != nil { return }
#endif
        if let event = socketTasks.transportEnded(error) { policy?.urlSession(self, didBecomeInvalidWithError: event.error) }
    }

    func completeSocketTask(_ task: URLSessionTask, error: Error?) {
        delegateQueue.addOperation { [self] in
            let observer = (task.delegate as? URLSessionTaskDelegate) ?? (policy as? URLSessionTaskDelegate)
            observer?.urlSession(self, task: task, didCompleteWithError: error)
            if let event = socketTasks.remove(task) { policy?.urlSession(self, didBecomeInvalidWithError: event.error) }
        }
    }

    public func streamTask(withHostName hostname: String, port: Int) -> URLSessionStreamTask {
        let task = URLSessionStreamTask(owner: self, id: socketTasks.identifier(), host: hostname, port: port)
        if !socketTasks.add(task, owner: self) { task.cancel() }
#if os(Android)
        if background != nil { task.rejectBackground() }
#endif
        return task
    }

    // Preserve explicitly typed Foundation tasks while giving the inferred API
    // the HostNet socket transport. Corelibs' message methods are non-open.
    @_disfavoredOverload
    public override func webSocketTask(with url: URL) -> FoundationNetworking.URLSessionWebSocketTask {
        super.webSocketTask(with: url)
    }

    @_disfavoredOverload
    public override func webSocketTask(with url: URL, protocols: [String]) -> FoundationNetworking.URLSessionWebSocketTask {
        super.webSocketTask(with: url, protocols: protocols)
    }

    @_disfavoredOverload
    public override func webSocketTask(with request: URLRequest) -> FoundationNetworking.URLSessionWebSocketTask {
        super.webSocketTask(with: request)
    }

    public func webSocketTask(with url: URL) -> URLSessionWebSocketTask {
        webSocketTask(with: URLRequest(url: url))
    }

    public func webSocketTask(with url: URL, protocols: [String]) -> URLSessionWebSocketTask {
        makeWebSocket(URLRequest(url: url), protocols: protocols)
    }

    public func webSocketTask(with request: URLRequest) -> URLSessionWebSocketTask {
        makeWebSocket(request, protocols: [])
    }

    private func makeWebSocket(_ request: URLRequest, protocols: [String]) -> URLSessionWebSocketTask {
        let request = requestWithHeaders(request)
        let task = URLSessionWebSocketTask(owner: self, id: socketTasks.identifier(), request: request, protocols: protocols)
        if !socketTasks.add(task, owner: self) { task.cancel() }
#if os(Android)
        if background != nil { task.rejectBackground() }
#endif
        return task
    }

    private func requestWithHeaders(_ request: URLRequest) -> URLRequest {
        var request = initial(request)
        for (name, value) in configuration.httpAdditionalHeaders ?? [:] {
            if let name = name as? String, let value = value as? String, request.value(forHTTPHeaderField: name) == nil {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        return request
    }

#if os(Android)
    private func rejectBackgroundData(_ request: URLRequest, completion: BackgroundCompletion) -> URLSessionUploadTask? {
        background?.make(request, file: nil, uploading: true, completion: completion,
                         refusal: URLError(.unsupportedURL)) as? URLSessionUploadTask
    }
#endif

    public override func dataTask(with request: URLRequest) -> URLSessionDataTask {
#if os(Android)
        if let rejected = rejectBackgroundData(request, completion: .delegate) { return rejected }
#endif
        return super.dataTask(with: initial(request))
    }

    public override func dataTask(with url: URL) -> URLSessionDataTask {
        dataTask(with: URLRequest(url: url))
    }

    public override func dataTask(with request: URLRequest, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
#if os(Android)
        if let rejected = rejectBackgroundData(request, completion: .data(completionHandler)) { return rejected }
#endif
        return super.dataTask(with: initial(request), completionHandler: completionHandler)
    }

    public override func dataTask(with url: URL, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        dataTask(with: URLRequest(url: url), completionHandler: completionHandler)
    }

    public override func downloadTask(with request: URLRequest) -> URLSessionDownloadTask {
#if os(Android)
        if let background {
            return background.make(requestWithHeaders(request), file: nil, uploading: false, completion: .delegate) as! URLSessionDownloadTask
        }
#endif
        return super.downloadTask(with: initial(request))
    }

    public override func downloadTask(with url: URL) -> URLSessionDownloadTask {
        downloadTask(with: URLRequest(url: url))
    }

    public override func downloadTask(with request: URLRequest, completionHandler: @escaping @Sendable (URL?, URLResponse?, Error?) -> Void) -> URLSessionDownloadTask {
#if os(Android)
        if let background {
            return background.make(requestWithHeaders(request), file: nil, uploading: false, completion: .file(completionHandler)) as! URLSessionDownloadTask
        }
#endif
        return super.downloadTask(with: initial(request)) { file, response, error in
            Self.deliverDownload(file) { completionHandler(file, response, error) }
        }
    }

    // FoundationNetworking leaves the file in the temporary directory.
    // The recipient can move it and put a different file at the same path.
    static func deliverDownload(_ file: URL?, _ receive: () -> Void) {
        func identity(_ url: URL) -> (UInt64, UInt64)? {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let device = attributes[.systemNumber] as? NSNumber,
                  let number = attributes[.systemFileNumber] as? NSNumber else { return nil }
            return (device.uint64Value, number.uint64Value)
        }
        let before = file.flatMap(identity)
        receive()
        guard let file, let before, let after = identity(file), before == after else { return }
        do { try FileManager.default.removeItem(at: file) }
        catch { NSLog("Cannot remove the temporary URLSession download") }
    }

    public override func downloadTask(with url: URL, completionHandler: @escaping @Sendable (URL?, URLResponse?, Error?) -> Void) -> URLSessionDownloadTask {
        downloadTask(with: URLRequest(url: url), completionHandler: completionHandler)
    }

    public override func uploadTask(with request: URLRequest, fromFile file: URL) -> URLSessionUploadTask {
#if os(Android)
        if let background {
            return background.make(requestWithHeaders(request), file: file, uploading: true, completion: .delegate) as! URLSessionUploadTask
        }
#endif
        return super.uploadTask(with: initial(fileUploadRequest(request)), fromFile: file)
    }

    public override func uploadTask(with request: URLRequest, fromFile file: URL, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
#if os(Android)
        if let background {
            return background.make(requestWithHeaders(request), file: file, uploading: true, completion: .data(completionHandler)) as! URLSessionUploadTask
        }
#endif
        let task = uploadTask(with: request, fromFile: file)
        (delegate as? Forwarder)?.completeUpload(task, expected: (try? foregroundUploadFileSize(file)) ?? NSURLSessionTransferSizeUnknown,
                                                completion: completionHandler)
        return task
    }

    public override func uploadTask(with request: URLRequest, from body: Data) -> URLSessionUploadTask {
#if os(Android)
        if let rejected = rejectBackgroundData(request, completion: .delegate) { return rejected }
#endif
        return super.uploadTask(with: initial(request), from: body)
    }

    public override func uploadTask(with request: URLRequest, from body: Data?, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
#if os(Android)
        if let rejected = rejectBackgroundData(request, completion: .data(completionHandler)) { return rejected }
#endif
        guard let body else { return super.uploadTask(with: initial(request), from: nil, completionHandler: completionHandler) }
        let task = uploadTask(with: request, from: body)
        (delegate as? Forwarder)?.completeUpload(task, expected: Int64(body.count), completion: completionHandler)
        return task
    }

    public override func uploadTask(withStreamedRequest request: URLRequest) -> URLSessionUploadTask {
#if os(Android)
        if let rejected = rejectBackgroundData(request, completion: .delegate) { return rejected }
#endif
        var request = initial(request)
        // Corelibs uses chunked framing for upload streams.
        request.setValue(nil, forHTTPHeaderField: "Content-Length")
        return super.uploadTask(withStreamedRequest: request)
    }
}
#endif
