// `async` calls of `URLSession`. On Windows all of them; elsewhere off Apple's systems Foundation has them, only `bytes` is missing.
#if canImport(FoundationNetworking)
import FoundationNetworking

/// One value that comes later, before or after somebody waits for it.
final class Later<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var waiter: CheckedContinuation<Value, Error>?

    func set(_ new: Result<Value, Error>) {
        let waiter = lock.withLock { () -> CheckedContinuation<Value, Error>? in
            guard result == nil else { return nil }
            result = new
            defer { self.waiter = nil }
            return self.waiter
        }
        waiter?.resume(with: new)
    }

    func get(from task: URLSessionTask) async throws -> Value {
        try await withTaskCancellationHandler {
            task.resume()
            return try await withCheckedThrowingContinuation { continuation in
                let known = lock.withLock { () -> Result<Value, Error>? in
                    if result == nil { waiter = continuation }
                    return result
                }
                if let known { continuation.resume(with: known) }
            }
        } onCancel: {
            task.cancel()
        }
    }
}

#if os(Windows)
/// A URLProtocol of the app can end well and never say what the answer is. Who waits for an answer gets an error.
private func whole<Value>(_ value: Value?, _ response: URLResponse?, _ error: Error?, _ url: URL?) -> Result<(Value, URLResponse), Error> {
    if let error { return .failure(error) }
    guard let value, let response else { return .failure(URLError.noAnswer(for: url)) }
    return .success((value, response))
}

extension URLSession {
    private func load(_ request: URLRequest, _ body: Body?, _ delegate: URLSessionTaskDelegate?) async throws -> (Data, URLResponse) {
        let answer = Later<(Data, URLResponse)>()
        let sink = Sink.data { data, response, error in answer.set(whole(data, response, error, request.url)) }
        let task: URLSessionDataTask = body == nil ? add(request, as: URLSessionDataTask.init, delegate: delegate, sink: sink)
            : add(request, as: URLSessionUploadTask.init, delegate: delegate, body: body, sink: sink)
        return try await answer.get(from: task)
    }

    public func data(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await load(request, nil, delegate)
    }

    public func data(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await load(URLRequest(url: url), nil, delegate)
    }

    public func upload(for request: URLRequest, fromFile fileURL: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await load(request, .file(fileURL), delegate)
    }

    public func upload(for request: URLRequest, from bodyData: Data, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
        try await load(request, .data(bodyData), delegate)
    }

    /// The caller removes the file.
    public func download(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
        let answer = Later<(URL, URLResponse)>()
        let sink = Sink.file { file, response, error in answer.set(whole(file, response, error, request.url)) }
        return try await answer.get(from: add(request, as: URLSessionDownloadTask.init, delegate: delegate, sink: sink))
    }

    public func download(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
        try await download(for: URLRequest(url: url), delegate: delegate)
    }

    public func bytes(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (AsyncBytes, URLResponse) {
        let answer = Later<URLResponse>()
        let stream = ByteStream { answer.set($0) }
        let task = add(request, as: URLSessionDataTask.init, delegate: delegate, sink: .bytes(stream))
        stream.askForMore = { [weak task] in task?.proceed() }
        let response = try await answer.get(from: task)
        return (AsyncBytes(reader: .init(task: task, stream: stream)), response)
    }

    public func bytes(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (AsyncBytes, URLResponse) {
        try await bytes(for: URLRequest(url: url), delegate: delegate)
    }
}
#else
// Swift 6.4.4 queues cancellation and the redirect reply on the native
// task's serial queue. Its public state getter uses a different queue.
// Locate the immutable queue once on an idle task, then inspect only that
// field on a live task. Never copy a concurrently changing stored property.
private enum RedirectQueue {
    static let index = Mirror(reflecting: URLSessionTask()).children.enumerated()
        .first { $0.element.label == "workQueue" }?.offset

    static func of(_ task: URLSessionTask) -> DispatchQueue? {
        guard let index else { return nil }
        var mirror: Mirror? = Mirror(reflecting: task)
        while let current = mirror {
            if current.subjectType == URLSessionTask.self {
                guard let field = current.children.dropFirst(index).first,
                      field.label == "workQueue" else { return nil }
                return field.value as? DispatchQueue
            }
            mirror = current.superclassMirror
        }
        return nil
    }
}

/// Corelibs may deliver data and even finish the task before a response
/// decision returns. Keep these events private until the policy allows them.
final class Forwarder: NSObject, FoundationNetworking.URLSessionDataDelegate,
                               FoundationNetworking.URLSessionDownloadDelegate, @unchecked Sendable {
    private var delegate: URLSessionDelegate?
    // FoundationNetworking can skip a task-only delegate on redirect.
    // The session delegate routes events by the native task identifier.
    private struct Request {
        let policy: URLSessionTaskDelegate?
        let stream: ByteStream?
        var hasAnswer = false
    }
    private struct Pending {
        var pieces: [Data] = []
        var finished = false
        var error: Error?
    }
    private struct Upload {
        let answer: @Sendable (Data?, URLResponse?, Error?) -> Void
        let expected: Int64
        var sent: Int64 = 0
        var body = Data()
    }
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var cancelling = false
    private var decisions = 0
    private var invalidation: (@Sendable () -> Void)?
    private var rejected: Set<Int> = []
    private var uploads: [Int: Upload] = [:]
    private var requests: [Int: Request] = [:]
    private var downloads: [Int: ForegroundDownload] = [:]
    private var ordering: SessionQueue?

    init(delegate: URLSessionDelegate?) { self.delegate = delegate }

    var policy: URLSessionDelegate? { lock.withLock { delegate } }

    // Socket and background tasks can outlive the native transport. Drop
    // the last reference only when the session delivers its final event.
    func invalidate(_ session: URLSession, error: Error?) {
        let recipient = lock.withLock {
            defer { delegate = nil }
            return delegate
        }
        recipient?.urlSession(session, didBecomeInvalidWithError: error)
    }

    func register(_ task: URLSessionTask, policy: URLSessionTaskDelegate?, stream: ByteStream? = nil) {
        lock.withLock { requests[task.taskIdentifier] = Request(policy: policy, stream: stream) }
    }

    func remove(_ task: URLSessionTask) {
        _ = lock.withLock { requests.removeValue(forKey: task.taskIdentifier) }
    }

    var orderedQueue: SessionQueue? { lock.withLock { ordering } }

    func orderDownloads(on queue: OperationQueue) {
        guard !(queue is SessionQueue) else { return }
        lock.withLock {
            if ordering == nil { ordering = SessionQueue(self, queue) }
        }
    }

    func makeDownload(_ data: URLSessionDataTask, handler: ForegroundDownload.Completion?) -> URLSessionDownloadTask {
        let download = ForegroundDownload(data, handler: handler)
        let cancelled = lock.withLock {
            downloads[data.taskIdentifier] = download
            return cancelling
        }
        if cancelled { download.cancel() }
        return download
    }

    var hasDownloads: Bool { lock.withLock { !downloads.isEmpty } }
    var currentDownloads: [Int: ForegroundDownload] { lock.withLock { downloads } }

    private func visible(_ task: URLSessionTask) -> URLSessionTask {
        lock.withLock { downloads[task.taskIdentifier] ?? task }
    }

    private func observer(_ task: URLSessionTask) -> URLSessionTaskDelegate? {
        if let download = task as? ForegroundDownload, let observer = download.delegate as? URLSessionTaskDelegate {
            return observer
        }
        return lock.withLock { requests[task.taskIdentifier]?.policy ?? (delegate as? URLSessionTaskDelegate) }
    }

    func completeUpload(_ task: URLSessionUploadTask, expected: Int64,
                        completion: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) {
        lock.withLock { uploads[task.taskIdentifier] = Upload(answer: completion, expected: expected) }
    }

    // The transport can finish while the app still decides whether to
    // accept a response. The decision must still arrive before invalidation.
    func cancelResponses() {
        // Close the wrappers' controls before the native session can
        // cancel their transports directly. Never hold the map lock here.
        let active = lock.withLock {
            cancelling = true
            return downloads
        }
        for download in active.values { download.cancel() }
    }

    private func answered() {
        let notify = lock.withLock { () -> (@Sendable () -> Void)? in
            decisions -= 1
            guard decisions == 0 else { return nil }
            defer { invalidation = nil }
            return invalidation
        }
        notify?()
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let session = transport as! URLSession
        let id = dataTask.taskIdentifier
        if let download = lock.withLock({ downloads[id] }) {
            download.beginResponse()
            return completionHandler(.allow)
        }
        let cancelled = lock.withLock {
            pending[id] = Pending()
            decisions += 1
            return cancelling
        }
        let decide: @Sendable (URLSession.ResponseDisposition) -> Void = { [self] disposition in
            session.delegateQueue.addOperation { [self] in
                var decision = portableResponseDisposition(disposition)
                let held = lock.withLock { () -> Pending? in
                    guard let held = pending.removeValue(forKey: id) else { return nil }
                    if cancelling || (held.error as? URLError)?.code == .cancelled { decision = .cancel }
                    if decision == .cancel && !held.finished { rejected.insert(id) }
                    if decision == .allow { requests[id]?.hasAnswer = true }
                    return held
                }
                guard let held else { return }
                defer { answered() }
                if decision == .allow {
                    lock.withLock { requests[id]?.stream }?.begin(response)
                    for data in held.pieces { deliver(session, dataTask, data) }
                } else {
                    dataTask.cancel()
                }
                completionHandler(decision)
                if held.finished { finish(session, dataTask, decision == .allow ? held.error : URLError(.cancelled)) }
            }
        }
        if cancelled { return decide(.cancel) }
        if lock.withLock({ uploads[id] != nil }) { return decide(.allow) }
        guard let dataDelegate = observer(dataTask) as? URLSessionDataDelegate else { return decide(.allow) }
        dataDelegate.urlSession(session, dataTask: dataTask, didReceive: response, completionHandler: decide)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let session = transport as! URLSession
        let id = dataTask.taskIdentifier
        if let download = lock.withLock({ downloads[id] }) {
            download.append(data, session: session, observer: observer(download))
            return
        }
        let allowed = lock.withLock {
            if pending[id] != nil { pending[id]?.pieces.append(data); return false }
            return !rejected.contains(id)
        }
        if allowed { deliver(session, dataTask, data) }
    }

    private func deliver(_ session: URLSession, _ task: URLSessionDataTask, _ data: Data) {
        let id = task.taskIdentifier
        let (stream, receiver) = lock.withLock { () -> (ByteStream?, URLSessionDataDelegate?) in
            if uploads[id] != nil {
                uploads[id]?.body.append(data)
                return (nil, nil)
            }
            let request = requests[id]
            return (request?.stream, (request?.policy ?? delegate) as? URLSessionDataDelegate)
        }
        if let stream { stream.push(data) }
        else { receiver?.urlSession(session, dataTask: task, didReceive: data) }
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let session = transport as! URLSession
        let id = task.taskIdentifier
        if let download = lock.withLock({ downloads[id] }) {
            download.finish(session, observer: observer(download), error: error)
            _ = lock.withLock { downloads.removeValue(forKey: id) }
            return
        }
        let result: Error?? = lock.withLock {
            if pending[id] != nil {
                pending[id]?.finished = true
                pending[id]?.error = error
                return nil
            }
            return .some(rejected.remove(id) == nil ? error : URLError(.cancelled))
        }
        if let result { finish(session, task, result) }
    }

    private func finish(_ session: URLSession, _ task: URLSessionTask, _ error: Error?) {
        if let request = lock.withLock({ requests[task.taskIdentifier] }), let stream = request.stream {
            remove(task)
            stream.end(error ?? (request.hasAnswer ? nil : URLError(.badServerResponse)))
        } else if lock.withLock({ uploads[task.taskIdentifier] != nil }) {
            notifyUploadProgress(session, task, count: 0, sent: task.countOfBytesSent, expected: task.countOfBytesExpectedToSend)
            if let result = lock.withLock({ uploads.removeValue(forKey: task.taskIdentifier) }) {
                let failure = error ?? (task.response == nil ? URLError(.badServerResponse) : nil)
                result.answer(failure == nil ? result.body : nil, task.response, failure)
            }
        }
        else { observer(task)?.urlSession(session, task: task, didCompleteWithError: error) }
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, didBecomeInvalidWithError error: Error?) {
        let session = transport as! URLSession
        let notify: @Sendable () -> Void = { session.transportInvalidated(error) }
        let ready = lock.withLock {
            if decisions == 0 { return true }
            invalidation = notify
            return false
        }
        if ready { notify() }
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, task: URLSessionTask, didSendBodyData count: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend expected: Int64) {
        let session = transport as! URLSession
        notifyUploadProgress(session, visible(task), count: count, sent: sent, expected: expected)
    }

    private func notifyUploadProgress(_ session: URLSession, _ task: URLSessionTask, count: Int64, sent: Int64, expected: Int64) {
        let progress: (Int64, Int64) = lock.withLock {
            guard let upload = uploads[task.taskIdentifier] else { return (count, expected) }
            let delta = max(0, sent - upload.sent)
            if delta > 0 { uploads[task.taskIdentifier]?.sent = sent }
            return (delta, expected > 0 ? expected : upload.expected)
        }
        guard progress.0 > 0 else { return }
        let observer = (task.delegate as? URLSessionTaskDelegate) ?? self.observer(task)
        observer?.urlSession(session, task: task, didSendBodyData: progress.0,
                             totalBytesSent: sent, totalBytesExpectedToSend: progress.1)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let session = transport as! URLSession
        URLSession.deliverDownload(location) {
            (observer(downloadTask) as? URLSessionDownloadDelegate)?.urlSession(session, downloadTask: downloadTask, didFinishDownloadingTo: location)
        }
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, downloadTask: URLSessionDownloadTask, didWriteData count: Int64, totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        let session = transport as! URLSession
        (observer(downloadTask) as? URLSessionDownloadDelegate)?.urlSession(session, downloadTask: downloadTask, didWriteData: count, totalBytesWritten: written, totalBytesExpectedToWrite: expected)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, downloadTask: URLSessionDownloadTask, didResumeAtOffset offset: Int64, expectedTotalBytes expected: Int64) {
        let session = transport as! URLSession
        (observer(downloadTask) as? URLSessionDownloadDelegate)?.urlSession(session, downloadTask: downloadTask, didResumeAtOffset: offset, expectedTotalBytes: expected)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let session = transport as! URLSession
        guard let queue = RedirectQueue.of(task) else {
            NSLog("HostNet cannot order the redirect on this FoundationNetworking runtime. Cancelling the request.")
            visible(task).cancel()
            return
        }
        let task = visible(task)
        let proposed = URLSession.redirect(request, from: response.url)
        let decide: @Sendable (URLRequest?) -> Void = { [self] answer in
            let next = answer.map { URLSession.redirect($0, from: response.url) }
            // Cancel first marks the task, then queues withdrawal of the
            // redirect. If it ran first, skip the answer. If it arrives
            // during this block, withdrawal cannot be enqueued until after
            // the reply. Never change a suspension owned by the caller.
            queue.async { [self] in
                guard !lock.withLock({ cancelling }) else { return }
                switch task.state {
                case .running, .suspended: completionHandler(next)
                default: break
                }
            }
        }
        guard let taskDelegate = observer(task) else { return decide(proposed) }
        taskDelegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                newRequest: proposed, completionHandler: decide)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let session = transport as! URLSession
        guard let delegate = policy else { return completionHandler(.performDefaultHandling, nil) }
        delegate.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let session = transport as! URLSession
        let task = visible(task)
        guard let taskDelegate = observer(task) else { return urlSession(session, didReceive: challenge, completionHandler: completionHandler) }
        taskDelegate.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, task: URLSessionTask, willBeginDelayedRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLSession.DelayedRequestDisposition, URLRequest?) -> Void) {
        let session = transport as! URLSession
        let task = visible(task)
        guard let taskDelegate = observer(task) else { return completionHandler(.continueLoading, nil) }
        taskDelegate.urlSession(session, task: task, willBeginDelayedRequest: request, completionHandler: completionHandler)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, task: URLSessionTask, needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void) {
        let session = transport as! URLSession
        let task = visible(task)
        guard let taskDelegate = observer(task) else { return completionHandler(nil) }
        taskDelegate.urlSession(session, task: task, needNewBodyStream: completionHandler)
    }

    func urlSession(_ transport: FoundationNetworking.URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                    completionHandler: @escaping @Sendable (CachedURLResponse?) -> Void) {
        let session = transport as! URLSession
        if lock.withLock({ downloads[dataTask.taskIdentifier] != nil }) { return completionHandler(nil) }
        guard let dataDelegate = observer(dataTask) as? URLSessionDataDelegate else { return completionHandler(proposedResponse) }
        dataDelegate.urlSession(session, dataTask: dataTask, willCacheResponse: proposedResponse, completionHandler: completionHandler)
    }
}

extension URLSession {
    /// Unread bytes wait in memory. Foundation cannot hold the server back here.
    public func bytes(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (AsyncBytes, URLResponse) {
#if os(Android)
        if background != nil {
            NSLog("Background URLSession does not support bytes(for:)")
            throw URLError(.unsupportedURL)
        }
#endif
        let answer = Later<URLResponse>()
        let stream = ByteStream { answer.set($0) }
        let task = dataTask(with: request)
        forwarder.register(task, policy: delegate, stream: stream)
        let response = try await answer.get(from: task)
        return (AsyncBytes(reader: .init(task: task, stream: stream)), response)
    }

    public func bytes(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (AsyncBytes, URLResponse) {
        try await bytes(for: URLRequest(url: url), delegate: delegate)
    }
}
#endif

extension URLSession {
    /// The body of an answer, byte by byte, while it comes. On Windows reading slowly slows the server down.
    public struct AsyncBytes: AsyncSequence, Sendable {
        public typealias Element = UInt8

        /// Stops the request when nobody can read it any more.
        final class Reader: Sendable {
            let task: URLSessionDataTask
            let stream: ByteStream
            init(task: URLSessionDataTask, stream: ByteStream) { (self.task, self.stream) = (task, stream) }
            deinit { task.cancel() }
        }

        let reader: Reader
        public var task: URLSessionDataTask { reader.task }

        public struct Iterator: AsyncIteratorProtocol {
            let reader: Reader
            private var piece: [UInt8] = []
            private var place = 0

            init(reader: Reader) { self.reader = reader }

            public mutating func next() async throws -> UInt8? {
                while place == piece.count {
                    let reader = reader
                    let next = try await withTaskCancellationHandler { try await reader.stream.next() } onCancel: { reader.task.cancel() }
                    guard let next else { return nil }
                    (piece, place) = (Array(next), 0)
                }
                defer { place += 1 }
                return piece[place]
            }
        }

        public func makeAsyncIterator() -> Iterator { Iterator(reader: reader) }
    }
}

/// On Windows it holds at most one piece: the next is asked for when somebody takes it.
final class ByteStream: @unchecked Sendable {
    private let lock = NSLock()
    private let onResponse: @Sendable (Result<URLResponse, Error>) -> Void
    private var pieces: [Data] = []
    private var ending: Result<Data?, Error>?
    private var waiter: CheckedContinuation<Data?, Error>?
    var askForMore: @Sendable () -> Void = {}

    init(onResponse: @escaping @Sendable (Result<URLResponse, Error>) -> Void) { self.onResponse = onResponse }

    func begin(_ response: URLResponse) { onResponse(.success(response)) }

    func push(_ data: Data) {
        let waiter = lock.withLock { () -> CheckedContinuation<Data?, Error>? in
            defer { self.waiter = nil }
            if self.waiter == nil { pieces.append(data) }
            return self.waiter
        }
        guard let waiter else { return }
        waiter.resume(returning: data)
        askForMore()
    }

    func end(_ error: Error?) {
        let result: Result<Data?, Error> = error.map { .failure($0) } ?? .success(nil)
        let waiter = lock.withLock { () -> CheckedContinuation<Data?, Error>? in
            ending = result
            defer { self.waiter = nil }
            return self.waiter
        }
        if let error { onResponse(.failure(error)) }
        waiter?.resume(with: result)
    }

    /// One reader at a time.
    func next() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            let result = lock.withLock { () -> Result<Data?, Error>? in
                if !pieces.isEmpty { return .success(pieces.removeFirst()) }
                if ending == nil {
                    precondition(waiter == nil, "two readers of the same bytes")
                    waiter = continuation
                }
                return ending
            }
            guard let result else { return }
            continuation.resume(with: result)
            if case .success(.some) = result { askForMore() }
        }
    }
}

// MARK: Lines

extension AsyncSequence where Element == UInt8 {
    /// The lines of UTF-8 text. Like Apple's, it leaves empty lines out.
    public var lines: AsyncLineSequence<Self> { AsyncLineSequence(base: self) }
}

public struct AsyncLineSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = String
    let base: Base

    public struct AsyncIterator: AsyncIteratorProtocol {
        var bytes: Base.AsyncIterator
        private var line: [UInt8] = []

        init(bytes: Base.AsyncIterator) { self.bytes = bytes }

        public mutating func next() async throws -> String? {
            while let byte = try await bytes.next() {
                line.append(byte)
                guard let length = endOfLine() else { continue }
                line.removeLast(length)
                if !line.isEmpty { return take() }
            }
            return line.isEmpty ? nil : take()
        }

        private mutating func take() -> String {
            defer { line.removeAll(keepingCapacity: true) }
            return String(decoding: line, as: UTF8.self)
        }

        /// The length of the line break at the end: LF, VT, FF, CR, NEL, LS, PS. The LF of CR LF ends an empty line.
        private func endOfLine() -> Int? {
            switch line.last! {
            case 0x0A...0x0D: 1
            case 0x85 where line.suffix(2) == [0xC2, 0x85]: 2
            case 0xA8, 0xA9: line.suffix(3).starts(with: [0xE2, 0x80]) && line.count > 2 ? 3 : nil
            default: nil
            }
        }
    }

    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(bytes: base.makeAsyncIterator()) }
}

extension AsyncLineSequence: Sendable where Base: Sendable {}
#endif
