#if os(Windows)
import FoundationNetworking

/// Where the answer goes.
enum Sink: Sendable {
    case delegate
    case data(@Sendable (Data?, URLResponse?, Error?) -> Void)
    /// Without a handler the delegate gets the file, and the file is removed after that.
    case file((@Sendable (URL?, URLResponse?, Error?) -> Void)?)
    case bytes(ByteStream)
}

open class URLSessionTask: NSObject, NSCopying, @unchecked Sendable {
    public enum State: Int, Sendable { case running = 0, suspended, canceling, completed }

    public static let defaultPriority: Float = 0.5
    public static let lowPriority: Float = 0.25
    public static let highPriority: Float = 0.75

    struct Job {
        var session: URLSession
        var settings: URLSessionConfiguration
        var identifier: Int
        var request: URLRequest
        var body: Body?
        var delegate: URLSessionTaskDelegate?
        var sink: Sink
    }

    private struct Now {
        var state = State.suspended
        var request: URLRequest
        var body: Body?
        var delegate: URLSessionTaskDelegate?
        var response: URLResponse?
        var error: Error?
        var priority = URLSessionTask.defaultPriority
        var name: String?
        var received: Int64 = 0, toReceive: Int64 = 0, sent: Int64 = 0, toSend: Int64 = 0

        var startedAt: Date?
        /// A redirect starts a new attempt. Events of an older one do not count.
        var attempt = 0
        var redirects = 0
        var load: Load?
        /// The last answer before a redirect, read to its end so that its connection can be used again.
        var leftover: (attempt: Int, load: Load)?
        /// What the load waits for while the task is suspended.
        var whenResumed: (@Sendable () -> Void)?
        var collected = Data()
        var file: TemporaryFile?
    }

    private let job: Job
    private let lock = NSLock()
    private var now: Now

    init(_ job: Job) {
        self.job = job
        now = Now(request: job.request, body: job.body, delegate: job.delegate)
        super.init()
        progress.cancellationHandler = { [weak self] in self?.cancel() }
    }

    open override func copy() -> Any { self }
    open func copy(with zone: NSZone?) -> Any { self }

    // MARK: What the app reads

    public let progress = Progress(totalUnitCount: -1)
    open var taskIdentifier: Int { job.identifier }
    open var originalRequest: URLRequest? { job.request }
    open var currentRequest: URLRequest? { lock.withLock { now.request } }
    open var response: URLResponse? { lock.withLock { now.response } }
    open var error: Error? { lock.withLock { now.error } }
    open var state: State { lock.withLock { now.state } }
    open var countOfBytesReceived: Int64 { lock.withLock { now.received } }
    open var countOfBytesExpectedToReceive: Int64 { lock.withLock { now.toReceive } }
    open var countOfBytesSent: Int64 { lock.withLock { now.sent } }
    open var countOfBytesExpectedToSend: Int64 { lock.withLock { now.toSend } }
    open var delegate: URLSessionTaskDelegate? {
        get { lock.withLock { now.delegate } }
        set { lock.withLock { now.delegate = newValue } }
    }
    open var priority: Float {
        get { lock.withLock { now.priority } }
        set { lock.withLock { now.priority = newValue } }
    }
    open var taskDescription: String? {
        get { lock.withLock { now.name } }
        set { lock.withLock { now.name = newValue } }
    }

    // MARK: What the app does

    open func resume() {
        let action: (() -> Void)? = lock.withLock {
            guard now.state == .suspended else { return nil }
            now.state = .running
            if now.startedAt == nil {
                now.startedAt = Date()
                return begin
            }
            defer { now.whenResumed = nil }
            return now.whenResumed
        }
        action?()
    }

    /// Nothing more is read after the piece that is on its way.
    open func suspend() {
        lock.withLock { if now.state == .running { now.state = .suspended } }
    }

    open func cancel() {
        let isOpen = lock.withLock {
            guard now.state == .running || now.state == .suspended else { return false }
            now.state = .canceling
            return true
        }
        if isOpen { finish(URLError(.cancelled, for: job.request.url, "cancelled")) }
    }

    // MARK: The request

    private func begin() {
        let request = job.request
        if job.body == nil, request.httpBody == nil, let stream = request.httpBodyStream {
            // Only this block reads it from now on.
            nonisolated(unsafe) let stream = stream
            DispatchQueue.global().async { [self] in
                do {
                    let limit = Date() + job.settings.timeoutIntervalForResource
                    let data = try stream.readToEnd {
                        if state == .completed { throw URLError(.cancelled) }
                        if Date() > limit { throw URLError(.timedOut, for: request.url, "reading the body took too long") }
                    }
                    lock.withLock { now.body = .data(data) }
                    attempt(request)
                } catch {
                    finish(error)
                }
            }
            return
        }
        if job.body == nil, let data = request.httpBody { lock.withLock { now.body = .data(data) } }
        attempt(request)
    }

    private func attempt(_ request: URLRequest) {
        guard let url = request.url?.absoluteURL else { return finish(URLError(.badURL, for: nil, "no address")) }
        guard request.cachePolicy != .returnCacheDataDontLoad, job.settings.requestCachePolicy != .returnCacheDataDontLoad else {
            return finish(URLError(.resourceUnavailable, for: url, "not in the cache"))
        }
        let (number, body, startedAt) = lock.withLock {
            now.request = request
            now.attempt += 1
            return (now.attempt, now.body, now.startedAt!)
        }
        let handler: LoadHandler = { [weak self] event in self?.handle(event, of: number) }
        let prepared = prepare(request, url, body)

        // A request does not say if its 60 s were set or are the default.
        let idle = request.timeoutInterval == 60 ? job.settings.timeoutIntervalForRequest : request.timeoutInterval
        let limits = Limits(idle: idle, total: job.settings.timeoutIntervalForResource + startedAt.timeIntervalSinceNow, waitsForNetwork: job.settings.waitsForConnectivity)

        let load: Load
        let kinds = (job.settings.protocolClasses ?? []).lazy.compactMap { $0 as? URLProtocol.Type }
        if let kind = kinds.first(where: { $0.canInit(with: prepared) }) {
            load = ProtocolLoad(kind, request: prepared, limits: limits, handler: handler)
        } else {
            switch url.scheme?.lowercased() {
            case "http", "https":
                load = WireLoad(client: job.session.client, request: prepared, url: url, body: body, limits: limits, handler: handler)
            case "file":
                // A server may not send a request to the files of this computer.
                if number > 1 { return finish(URLError(.noPermissionsToReadFile, for: url, "a redirect to a file")) }
                load = FileLoad(url: url, handler: handler)
            default:
                return finish(URLError(.unsupportedURL, for: url, "unsupported URL"))
            }
        }
        let isOpen = lock.withLock {
            guard now.attempt == number, now.state != .canceling, now.state != .completed else { return false }
            now.load = load
            if now.state == .suspended { now.whenResumed = { load.start() } }
            return now.state == .running
        }
        if isOpen { load.start() }
    }

    private func prepare(_ request: URLRequest, _ url: URL, _ body: Body?) -> URLRequest {
        var prepared = request
        func add(_ name: String, _ value: String) {
            if prepared.value(forHTTPHeaderField: name) == nil { prepared.setValue(value, forHTTPHeaderField: name) }
        }
        // What proves who the user is stays with the server that the app has asked.
        let isAway = origin(url) != origin(job.request.url?.absoluteURL), secrets = ["authorization", "cookie", "proxy-authorization"]
        for (name, value) in job.settings.httpAdditionalHeaders ?? [:] where !isAway || !secrets.contains("\(name)".lowercased()) {
            add("\(name)", "\(value)")
        }
        // These follow from the body and the connection.
        for name in ["Content-Length", "Transfer-Encoding", "Connection"] { prepared.setValue(nil, forHTTPHeaderField: name) }
        add("Accept", "*/*")
        add("Accept-Encoding", "gzip, deflate")
        add("User-Agent", ProcessInfo.processInfo.processName)
        add("Accept-Language", Self.languages)
        switch body {
        case .file: add("Content-Type", "application/octet-stream")
        case .data(let data):
            prepared.httpBody = data
            if request.httpMethod == "POST" { add("Content-Type", "application/x-www-form-urlencoded") }
        case nil: break
        }
        if usesCookies(request), let cookies = job.settings.httpCookieStorage?.cookies(for: url), !cookies.isEmpty,
           let value = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] {
            add("Cookie", value)
        }
        return prepared
    }

    /// "de-CH,de;q=0.9,en;q=0.8"
    private static var languages: String {
        var all: [String] = []
        for language in Locale.preferredLanguages {
            for name in [language, String(language.prefix { $0 != "-" })] where !all.contains(name) { all.append(name) }
        }
        return all.prefix(6).enumerated().map { $0 == 0 ? $1 : "\($1);q=0.\(10 - $0)" }.joined(separator: ",")
    }

    private func origin(_ url: URL?) -> [String] { [url?.scheme, url?.host, url?.port.map(String.init)].map { $0?.lowercased() ?? "" } }

    private func usesCookies(_ request: URLRequest) -> Bool { job.settings.httpShouldSetCookies && request.httpShouldHandleCookies }

    // MARK: The answer

    private func handle(_ event: LoadEvent, of attempt: Int) {
        let (isCurrent, leftover) = lock.withLock { (attempt == now.attempt && now.load != nil, now.leftover?.attempt == attempt ? now.leftover?.load : nil) }
        guard isCurrent else {
            switch event {
            case .data: leftover?.proceed()
            case .ended: lock.withLock { if now.leftover?.attempt == attempt { now.leftover = nil } }
            default: break
            }
            return
        }
        switch event {
        case .response(let response, let cookies): gotResponse(response, cookies)
        case .redirected(let response, let request): askToFollow(response, request)
        case .data(let data): gotData(data)
        case .sent(let total, let expected): didSend(total, expected)
        case .waiting: tell { $0.urlSession($1, taskIsWaitingForConnectivity: $2) }
        case .ended(let error): finish(error)
        }
    }

    private func gotResponse(_ response: URLResponse, _ cookies: [String]) {
        if let response = response as? HTTPURLResponse, let url = response.url {
            if !cookies.isEmpty, usesCookies(job.request), job.settings.httpCookieAcceptPolicy != .never {
                let all = cookies.flatMap { HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": $0], for: url) }
                job.settings.httpCookieStorage?.setCookies(all, for: url, mainDocumentURL: currentRequest?.mainDocumentURL)
            }
            if let next = redirect(from: response) { return askToFollow(response, next) }
        }
        accept(response)
    }

    /// The request that a redirect asks for.
    private func redirect(from response: HTTPURLResponse) -> URLRequest? {
        guard [301, 302, 303, 307, 308].contains(response.statusCode), let place = response.value(forHTTPHeaderField: "Location"),
              let request = currentRequest, let old = request.url?.absoluteURL, var url = URL(string: place, relativeTo: old)?.absoluteURL else { return nil }
        if url.fragment == nil, let fragment = old.fragment, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) {
            parts.fragment = fragment
            url = parts.url ?? url
        }
        var next = request
        next.url = url
        let method = request.httpMethod ?? "GET"
        if (response.statusCode == 303 && method != "HEAD") || ([301, 302].contains(response.statusCode) && method == "POST") {
            next.httpMethod = "GET"
            next.httpBody = nil
            for name in ["Content-Type", "Content-Length", "Content-Encoding"] { next.setValue(nil, forHTTPHeaderField: name) }
        } else if method != "GET", case .data(let data) = lock.withLock({ now.body }) {
            next.httpBody = data
        }
        // Apple's never sends this one on, also not to the same server.
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        if origin(url) != origin(old) { next.setValue(nil, forHTTPHeaderField: "Cookie") }
        return next
    }

    private func askToFollow(_ response: HTTPURLResponse, _ request: URLRequest) {
        let answer: @Sendable (URLRequest?) -> Void = { [self] next in
            guard let next else { return accept(response) }
            let (old, isShort, isTooLong) = lock.withLock {
                defer { now.load = nil }
                now.redirects += 1
                // The delegate can have changed it. A file is not in the request, so it stays unless there is something else.
                if let data = next.httpBody {
                    now.body = .data(data)
                } else if case .data = now.body {
                    now.body = nil
                } else if ["GET", "HEAD"].contains(next.httpMethod ?? "GET") {
                    now.body = nil
                }
                let isShort = now.load is WireLoad && (0...65536).contains(response.expectedContentLength)
                now.leftover = isShort ? now.load.map { (now.attempt, $0) } : nil
                return (now.load, isShort, now.redirects > 20)
            }
            isShort ? old?.proceed() : old?.cancel()
            if isTooLong { return finish(URLError(.httpTooManyRedirects, for: next.url, "too many redirects")) }
            attempt(next)
        }
        guard let delegate = taskDelegate else { return answer(request) }
        tellOpen { [self] in
            delegate.urlSession(job.session, task: self, willPerformHTTPRedirection: response, newRequest: request, completionHandler: answer)
        }
    }

    private func accept(_ response: URLResponse) {
        let isPacked = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding") != nil
        let expected = isPacked ? NSURLSessionTransferSizeUnknown : response.expectedContentLength
        lock.withLock {
            now.response = response
            now.toReceive = expected
        }
        progress.totalUnitCount = expected
        switch job.sink {
        case .delegate:
            guard let delegate = delegate(for: URLSessionDataDelegate.self), let task = self as? URLSessionDataTask else { return proceed() }
            tellOpen { [self] in
                delegate.urlSession(job.session, dataTask: task, didReceive: response) { $0 == .allow ? self.proceed() : self.cancel() }
            }
        case .data: proceed()
        case .file:
            do {
                let file = try TemporaryFile()
                let isOpen = lock.withLock {
                    guard now.state != .completed else { return false }
                    now.file = file
                    return true
                }
                // Cancelled meanwhile: nobody else removes it.
                if !isOpen { file.close(); return file.remove() }
                proceed()
            } catch {
                finish(URLError(.cannotCreateFile, for: job.request.url, "\(error)"))
            }
        case .bytes(let stream):
            stream.begin(response)
            proceed()
        }
    }

    private func gotData(_ data: Data) {
        let count = Int64(data.count)
        let (received, expected, file) = lock.withLock {
            now.received += count
            if case .data = job.sink { now.collected.append(data) }
            return (now.received, now.toReceive, now.file)
        }
        progress.completedUnitCount = received
        switch job.sink {
        case .delegate:
            guard let delegate = delegate(for: URLSessionDataDelegate.self), let task = self as? URLSessionDataTask else { return proceed() }
            tellOpen { [self] in
                delegate.urlSession(job.session, dataTask: task, didReceive: data)
                proceed()
            }
        case .data: proceed()
        case .file:
            do { try file?.write(data) } catch { return finish(URLError(.cannotWriteToFile, for: job.request.url, "\(error)")) }
            guard let delegate = delegate(for: URLSessionDownloadDelegate.self), let task = self as? URLSessionDownloadTask else { return proceed() }
            tellOpen { [self] in
                delegate.urlSession(job.session, downloadTask: task, didWriteData: count, totalBytesWritten: received, totalBytesExpectedToWrite: expected)
                proceed()
            }
        case .bytes(let stream):
            // Nobody reads before the answer has come, so nobody would ask for the next piece.
            response == nil ? finish(URLError.noAnswer(for: job.request.url)) : stream.push(data)
        }
    }

    private func didSend(_ total: Int64, _ expected: Int64) {
        let count = lock.withLock {
            defer { (now.sent, now.toSend) = (total, expected) }
            return total - (total > now.sent ? now.sent : 0)
        }
        tell { $0.urlSession($1, task: $2, didSendBodyData: count, totalBytesSent: total, totalBytesExpectedToSend: expected) }
    }

    /// Asks for the next piece, or remembers it while the task is suspended.
    func proceed() {
        let load = lock.withLock { () -> Load? in
            if now.state == .suspended {
                if let load = now.load { now.whenResumed = { load.proceed() } }
                return nil
            }
            return now.load
        }
        load?.proceed()
    }

    private func finish(_ error: Error?) {
        let end = lock.withLock { () -> Now? in
            guard now.state != .completed else { return nil }
            // The last piece can come while the app cancels: it has cancelled.
            now.error = now.state == .canceling ? URLError(.cancelled, for: job.request.url, "cancelled") : error
            now.state = .completed
            defer { (now.load, now.leftover, now.file, now.collected, now.whenResumed) = (nil, nil, nil, Data(), nil) }
            return now
        }
        guard let end else { return }
        let error = end.error
        end.load?.cancel()
        end.leftover?.load.cancel()
        let session = job.session
        if case .bytes(let stream) = job.sink { stream.end(end.response == nil ? error ?? URLError.noAnswer(for: job.request.url) : error) }
        session.delegateQueue.addOperation { [self] in
            end.file?.close()
            switch job.sink {
            case .delegate: taskDelegate?.urlSession(session, task: self, didCompleteWithError: error)
            case .data(let handler): error == nil ? handler(end.collected, end.response, nil) : handler(nil, nil, error)
            case .file(let handler?):
                if error != nil { end.file?.remove() }
                error == nil ? handler(end.file?.url, end.response, nil) : handler(nil, nil, error)
            case .file(nil):
                if error == nil, let file = end.file, let task = self as? URLSessionDownloadTask, let delegate = delegate(for: URLSessionDownloadDelegate.self) {
                    delegate.urlSession(session, downloadTask: task, didFinishDownloadingTo: file.url)
                }
                end.file?.remove()
                taskDelegate?.urlSession(session, task: self, didCompleteWithError: error)
            case .bytes: break
            }
            session.remove(self)
        }
    }

    // MARK: Delegates

    private var taskDelegate: URLSessionTaskDelegate? { delegate ?? job.session.delegate as? URLSessionTaskDelegate }

    private func delegate<T>(for kind: T.Type) -> T? { delegate as? T ?? job.session.delegate as? T }

    private func tell(_ call: @escaping @Sendable (URLSessionTaskDelegate, URLSession, URLSessionTask) -> Void) {
        guard let delegate = taskDelegate else { return }
        tellOpen { [self] in call(delegate, job.session, self) }
    }

    /// Not after the task has ended: `didCompleteWithError` is the last call. As with Apple's that holds only on a serial queue, which Apple asks
    /// for: on another one a call that takes long is overtaken.
    private func tellOpen(_ call: @escaping @Sendable () -> Void) {
        job.session.delegateQueue.addOperation { [self] in if state != .completed || error == nil { call() } }
    }
}

open class URLSessionDataTask: URLSessionTask, @unchecked Sendable {}
open class URLSessionUploadTask: URLSessionDataTask, @unchecked Sendable {}

open class URLSessionDownloadTask: URLSessionTask, @unchecked Sendable {
    /// A download cannot go on later, so there is never resume data.
    open func cancel(byProducingResumeData completionHandler: @escaping @Sendable (Data?) -> Void) {
        cancel()
        completionHandler(nil)
    }
}

final class TemporaryFile: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("Download_\(UUID().uuidString).tmp")
        try Data().write(to: url)
        handle = try FileHandle(forWritingTo: url)
    }

    func write(_ data: Data) throws { try lock.withLock { try handle?.write(contentsOf: data) } }
    func close() { lock.withLock { try? handle?.close(); handle = nil } }
    func remove() { try? FileManager.default.removeItem(at: url) }
}

extension InputStream {
    fileprivate func readToEnd(_ mayGoOn: () throws -> Void) throws -> Data {
        open()
        defer { close() }
        var all = Data()
        var piece = [UInt8](repeating: 0, count: 65536)
        while true {
            try mayGoOn()
            let count = read(&piece, maxLength: piece.count)
            if count < 0 { throw URLError(.requestBodyStreamExhausted, for: nil, "\(streamError.map { "\($0)" } ?? "the body cannot be read")") }
            if count == 0 { return all }
            all.append(contentsOf: piece[..<count])
        }
    }
}
#endif
