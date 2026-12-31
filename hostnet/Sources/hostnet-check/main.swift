// Written like a file of an app: only Foundation is imported. Needs the server in `rust/examples`.
// On a Mac the same checks run against Apple's own URLSession: they must pass there too.
import Foundation

struct Failed: Error, CustomStringConvertible { let description: String }

func expect(_ condition: Bool, _ text: @autoclosure () async -> String, line: Int = #line) async throws {
    if !condition { throw Failed(description: "line \(line): \(await text())") }
}

let base = "http://127.0.0.1:\(CommandLine.arguments.dropFirst().first ?? "18080")"
let isOnline = CommandLine.arguments.contains("online")
func url(_ path: String) -> URL { URL(string: base + path)! }
func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }
func failure(_ work: () async throws -> Void) async -> URLError.Code? {
    do { try await work() } catch { return (error as? URLError)?.code }
    return nil
}

func reason(_ address: String) async -> String {
    do { _ = try await URLSession.shared.data(from: URL(string: address)!) } catch { return error.localizedDescription }
    return "no error"
}

final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&value) } }
    var now: Value { with { $0 } }
}

/// Writes down each call.
final class Recorder: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    let calls = Box<[String]>([])
    let data = Box(Data())
    let done = Box(false)
    let downloadURL = Box<URL?>(nil)
    let totalSent = Box<Int64>(0)
    let completions = Box<[Int]>([])
    var follow: @Sendable (URLRequest) -> URLRequest? = { $0 }
    let redirectContext = Box<[(ObjectIdentifier, ObjectIdentifier?)]>([])
    var onRedirect: @Sendable (URLSessionTask) -> Void = { _ in }
    var newBody: @Sendable () -> InputStream? = { nil }
    var deferDecision = false
    typealias Decision = @Sendable (URLSession.ResponseDisposition) -> Void
    let decision = Box<Decision?>(nil)
    func takeDecision() async throws -> Decision {
        for _ in 0..<250 {
            if let answer = decision.with({ value in defer { value = nil }; return value }) { return answer }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Failed(description: "missing response decision")
    }
    var disposition = URLSession.ResponseDisposition.allow
    var onData: @Sendable (URLSessionDataTask) -> Void = { _ in }
    func note(_ text: String) { calls.with { $0.append(text) } }
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) { note("invalid"); done.with { $0 = true } }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        note("redirect \(response.statusCode)")
        redirectContext.with { $0.append((ObjectIdentifier(session), OperationQueue.current.map(ObjectIdentifier.init))) }
        onRedirect(task)
        completionHandler(follow(request))
    }
    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) { note("waiting") }
    func urlSession(_ session: URLSession, task: URLSessionTask, needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void) {
        completionHandler(newBody())
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        totalSent.with { $0 = totalBytesSent }
        if totalBytesSent == totalBytesExpectedToSend { note("sent \(totalBytesSent)") }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        note("response \((response as! HTTPURLResponse).statusCode)")
        if deferDecision { decision.with { $0 = completionHandler } }
        else { completionHandler(disposition) }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { self.data.with { $0.append(data) }; onData(dataTask) }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten == totalBytesExpectedToWrite { note("wrote \(totalBytesWritten)") }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        downloadURL.with { $0 = location }
        note("file \((try? Data(contentsOf: location).count) ?? -1)")
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        completions.with { $0.append(task.taskIdentifier) }
        note("end \((error as? URLError)?.code.rawValue ?? 0)")
    }
    func end(_ session: URLSession) async throws {
        session.finishTasksAndInvalidate()
        for _ in 0..<1000 where !done.now { try await Task.sleep(for: .milliseconds(10)) }
        try await expect(done.now, "the session did not end")
    }
}

#if os(Android) || os(Linux)
final class AsyncPolicy: NSObject, URLSessionDataDelegate, Sendable {
    let calls = Box<[String]>([])
    let allow: Bool

    init(allow: Bool = false) { self.allow = allow }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        calls.with { $0.append("redirect \(response.statusCode) to \(request.url?.host ?? "?")") }
        return nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async
        -> URLSession.ResponseDisposition {
        if (response as? HTTPURLResponse)?.statusCode == 302 { return .allow }
        // Allow the server to finish before returning the disposition.
        try? await Task.sleep(for: .milliseconds(80))
        calls.with { $0.append("response \((response as? HTTPURLResponse)?.statusCode ?? 0)") }
        return allow ? .allow : .cancel
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        calls.with { $0.append("received body") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        calls.with { $0.append("completed \((error as? URLError)?.errorCode ?? 0)") }
    }
}
#endif

final class Stub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
        for part in ["a\n", "b\n"] { client?.urlProtocol(self, didLoad: Data(part.utf8)) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Starts and never says anything.
final class Silent: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "silent.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

/// Ends without an answer, or gives only data.
final class Headless: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "headless.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path == "/data" { client?.urlProtocol(self, didLoad: Data("x".utf8)) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Nil if the work does not end in time. It goes on then.
func within(_ limit: Duration, _ work: @escaping @Sendable () async -> String) async -> String? {
    let answer = Box<String?>(nil), clock = ContinuousClock(), start = clock.now
    Task { let text = await work(); answer.with { $0 = text } }
    while answer.now == nil, clock.now - start < limit { try? await Task.sleep(for: .milliseconds(10)) }
    return answer.now
}

func fresh(_ change: (URLSessionConfiguration) -> Void = { _ in }, _ delegate: URLSessionDelegate? = nil) -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    change(configuration)
    return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
}

typealias Check = (name: String, run: @Sendable () async throws -> String)
nonisolated(unsafe) var checks: [Check] = []
func check(_ name: String, _ run: @escaping @Sendable () async throws -> String) { checks.append((name, run)) }

check("get") {
    let (data, response) = try await URLSession.shared.data(from: url("/echo?x=1"))
    let answer = text(data)
    try await expect(answer.hasPrefix("GET /echo?x=1 HTTP/1.1\n"), answer)
    try await expect(!answer.lowercased().contains("curl"), "Foundation's curl did this: \(answer)")
    try await expect((response as? HTTPURLResponse)?.statusCode == 200 && response.mimeType == "text/plain" && response.textEncodingName == "utf-8", "\(response)")
    return "status, type, no curl"
}
check("post") {
    var request = URLRequest(url: url("/echo"))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("a: b", forHTTPHeaderField: "X-Text")
    request.httpBody = Data(#"{"a":1}"#.utf8)
    #if os(Windows)
    request.setValue("x\r\nX-Bad: 1", forHTTPHeaderField: "X-Value")
    request.setValue("x", forHTTPHeaderField: "X-Name: 1\nX-Bad: 1\nX-Rest")
    try await expect(!text(try await URLSession.shared.data(for: request).0).contains("\nX-Bad"), "a header inside a header")
    request.setValue(nil, forHTTPHeaderField: "X-Name: 1\nX-Bad: 1\nX-Rest")
    #endif
    let answer = text(try await URLSession.shared.data(for: request).0)
    try await expect(answer.hasSuffix(#"{"a":1}"#) && answer.lowercased().contains("content-length: 7\n") && answer.lowercased().contains("x-text: a: b\n"), answer)
    request.httpBody = Data()
    let empty = text(try await URLSession.shared.data(for: request).0)
    try await expect(empty.lowercased().contains("content-length: 0"), empty)
    return "headers and body"
}
check("upload") {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("hostnet ü \(UUID()).bin")
    let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0) })
    try data.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let sum = data.reduce(0) { $0 + UInt64($1) }
    var request = URLRequest(url: url("/echo"))
    request.httpMethod = "PUT"
    let recorder = Recorder()
    for answer in [try await URLSession.shared.upload(for: request, from: data, delegate: recorder), try await URLSession.shared.upload(for: request, fromFile: file, delegate: recorder)] {
        try await expect(text(answer.0).hasSuffix("3000000 bytes, sum \(sum)"), text(answer.0))
    }
    try await expect(recorder.calls.now == ["sent 3000000", "sent 3000000"], "\(recorder.calls.now)")
    let sent = text(try await URLSession.shared.upload(for: request, fromFile: file).0).lowercased()
    try await expect(sent.contains("content-type: application/octet-stream"), sent)
    #if os(Windows)
    // Apple's sends an empty body here and tells nobody.
    let missing = await failure { _ = try await URLSession.shared.upload(for: request, fromFile: file.appendingPathExtension("no")) }
    try await expect(missing == .fileDoesNotExist, "\(String(describing: missing))")
    #endif
    var streamed = request
    streamed.httpBodyStream = InputStream(data: Data("from a stream".utf8))
    let answer = text(try await URLSession.shared.data(for: streamed).0)
    try await expect(answer.hasSuffix("from a stream"), answer)
    return "data, file, stream, progress"
}

#if os(Android) || os(Linux)
check("upload-completion") {
    let source = Data(repeating: UInt8(ascii: "x"), count: 300_000)
    let recorder = Recorder()
    let session = fresh({ $0.timeoutIntervalForRequest = 3 }, recorder)
    var request = URLRequest(url: url("/echo"))
    request.httpMethod = "PUT"
    let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { next in
        session.uploadTask(with: request, from: source) { bytes, response, error in
            if let error { next.resume(throwing: error) }
            else if let bytes, let response { next.resume(returning: (bytes, response)) }
            else { next.resume(throwing: URLError(.badServerResponse)) }
        }.resume()
    }
    try await recorder.end(session)
    try await expect((response as? HTTPURLResponse)?.statusCode == 200 &&
                     text(data).hasSuffix("300000 bytes, sum 36000000"), text(data))
    try await expect(recorder.calls.now.contains("sent 300000"), "\(recorder.calls.now)")
    return "completion-handler upload preserves response and progress"
}

check("streamed-upload") {
    let source = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0) })
    let sum = source.reduce(0) { $0 + UInt64($1) }
    let recorder = Recorder()
    recorder.newBody = { InputStream(data: source) }
    let session = fresh({ $0.timeoutIntervalForRequest = 3 }, recorder)
    let address = url("/echo")
    var request = URLRequest(url: address)
    request.httpMethod = "POST"
    request.httpBodyStream = InputStream(data: source)
    request.setValue(String(source.count), forHTTPHeaderField: "Content-Length")
    let task = session.uploadTask(withStreamedRequest: request)
    task.resume()
    try await recorder.end(session)
    try await expect(text(recorder.data.now).hasSuffix("1000000 bytes, sum \(sum)"),
                     "body=\(text(recorder.data.now)) events=\(recorder.calls.now) error=\(String(describing: task.error))")
    try await expect(recorder.totalSent.now == 1_000_000, "sent=\(recorder.totalSent.now) events=\(recorder.calls.now)")
    return "the peer receives stream bytes and the upload delegate receives progress"
}
#endif

check("status") {
    let (data, response) = try await URLSession.shared.data(from: url("/status?code=503"))
    let answer = response as! HTTPURLResponse
    try await expect(answer.statusCode == 503 && text(data) == "body of the status" && answer.value(forHTTPHeaderField: "x-two") == "one, two", "\(answer)")
    var head = URLRequest(url: url("/gzip"))
    head.httpMethod = "HEAD"
    try await expect(try await URLSession.shared.data(for: head).0.isEmpty, "HEAD has a body")
    return "503 is an answer; HEAD"
}
check("stream") {
    for path in ["/stream", "/stream-gzip"] {
        let clock = ContinuousClock(), start = clock.now
        let (bytes, _) = try await URLSession.shared.bytes(from: url("\(path)?n=5&ms=100"))
        var lines: [String] = [], first: Duration?
        for try await line in bytes.lines { first = first ?? (clock.now - start); lines.append(line) }
        try await expect(lines.count == 10 && lines[9] == #"data: {"n": 4} ä你"#, "\(path) \(lines)")
        try await expect(first! < .milliseconds(250) && clock.now - start > .milliseconds(450), "\(path): first line after \(first!), all after \(clock.now - start)")
    }
    return "lines come while they are sent, also packed"
}
check("bytes") {
    let stop = Recorder()
    stop.follow = { _ in nil }
    let session = fresh({ $0.waitsForConnectivity = false }, stop)
    func read(_ path: String, _ delegate: URLSessionTaskDelegate? = nil) async throws -> (HTTPURLResponse, String) {
        let (bytes, response) = try await session.bytes(for: URLRequest(url: url(path)), delegate: delegate)
        var data = Data()
        for try await byte in bytes { data.append(byte) }
        return (response as! HTTPURLResponse, text(data))
    }
    let (status, body) = try await read("/status?code=503")
    try await expect(status.statusCode == 503 && body == "body of the status", "\(status.statusCode) \(body)")
    let big = try await read("/big?n=100").1
    try await expect(big.unicodeScalars.count == 100, "\(big.unicodeScalars.count)")
    // The delegate of the session decides, or the one of the request.
    try await expect(try await read("/redirect?n=1").0.statusCode == 302 && stop.calls.now.contains("redirect 302"), "\(stop.calls.now)")
    let follow = Recorder()
    let followed = try await read("/redirect?n=1", follow)
    try await expect(followed.0.statusCode == 200 && followed.1.hasPrefix("GET /echo") && follow.calls.now.contains("redirect 302"), "\(followed) \(follow.calls.now)")
    let code = await failure { _ = try await session.bytes(from: URL(string: "http://no-such-host.invalid/")!) }
    try await expect(code == .cannotFindHost, "\(String(describing: code))")
    let reading = Task { for try await _ in try await session.bytes(from: url("/stream?n=100&ms=100")).0 {} }
    try await Task.sleep(for: .milliseconds(250))
    reading.cancel()
    let cancelled = await failure { try await reading.value }
    try await expect(cancelled == .cancelled, "\(String(describing: cancelled))")
    return "status, body, redirects, an error, cancelled while it reads"
}

#if os(Android) || os(Linux)
check("portable-policy") {
    let plain = fresh { $0.timeoutIntervalForRequest = 3 }
    defer { plain.finishTasksAndInvalidate() }
    func ledger() async throws -> [Int] {
        text(try await plain.data(from: url("/policy-ledger")).0).split(separator: " ").compactMap { Int($0) }
    }
    let before = try await ledger()
    var destination = URLComponents(url: url("/policy-target"), resolvingAgainstBaseURL: false)!
    destination.host = "localhost"
    let (control, _) = try await plain.data(from: destination.url!)
    try await expect(text(control) == "reachable", "the destination did not answer the control request")

    var request = URLRequest(url: url("/policy-redirect"), timeoutInterval: 3)
    request.setValue("Bearer test-only", forHTTPHeaderField: "Authorization")
    let asyncSession = AsyncPolicy()
    let session = fresh({ $0.timeoutIntervalForRequest = 3 }, asyncSession)
    defer { session.finishTasksAndInvalidate() }
    let asyncTask = AsyncPolicy()
    let callback = Recorder()
    callback.follow = { _ in nil }
    let byteTask = AsyncPolicy()
    let (_, sessionResponse) = try await session.data(for: request)
    let (_, taskResponse) = try await plain.data(for: request, delegate: asyncTask)
    let (_, callbackResponse) = try await plain.data(for: request, delegate: callback)
    let (bytes, byteResponse) = try await plain.bytes(for: request, delegate: byteTask)
    var body = Data()
    for try await byte in bytes { body.append(byte) }
    let statuses = [sessionResponse, taskResponse, callbackResponse, byteResponse].compactMap { ($0 as? HTTPURLResponse)?.statusCode }
    try await expect(statuses == [302, 302, 302, 302] && text(body) == "moved", "redirection results: \(statuses)")
    for policy in [asyncSession, asyncTask, byteTask] {
        try await expect(policy.calls.now.filter { $0.hasPrefix("redirect") } == ["redirect 302 to localhost"], "\(policy.calls.now)")
    }
    try await expect(callback.calls.now.contains("redirect 302"), "\(callback.calls.now)")
    let after = try await ledger()
    let delta = zip(after, before).map { $0 - $1 }
    try await expect(delta == [4, 1, 0], "authorized origin requests, destination requests, destination authorization: \(delta)")

    let permitting = Recorder()
    permitting.follow = { next in
        var copy = next
        copy.setValue("Bearer test-only", forHTTPHeaderField: "Authorization")
        return copy
    }
    let configured = fresh { $0.httpAdditionalHeaders = ["aUtHoRiZaTiOn": "Bearer test-only"] }
    defer { configured.finishTasksAndInvalidate() }
    let allowed = try await [
        plain.data(for: request, delegate: permitting),
        plain.data(for: request),
        URLSession.shared.data(for: request),
        configured.data(from: url("/policy-redirect")),
    ]
    let followed = zip(try await ledger(), after).map { $0 - $1 }
    try await expect(allowed.allSatisfy { text($0.0) == "reachable" } && followed == [4, 4, 0]
                     && permitting.calls.now.contains("redirect 302"), "followed origin, destination, authorization: \(followed)")

    let responsePolicy = AsyncPolicy()
    let responseSession = fresh({ $0.timeoutIntervalForRequest = 3 }, responsePolicy)
    defer { responseSession.finishTasksAndInvalidate() }
    responseSession.dataTask(with: url("/status?code=200")).resume()
    for _ in 0..<300 where !responsePolicy.calls.now.contains("completed -999") { try await Task.sleep(for: .milliseconds(10)) }
    try await expect(responsePolicy.calls.now == ["response 200", "completed -999"], "\(responsePolicy.calls.now)")
    let responseCode = await failure { _ = try await plain.bytes(from: url("/status?code=200"), delegate: responsePolicy) }
    try await expect(responseCode == .cancelled && responsePolicy.calls.now.last == "response 200", "\(responsePolicy.calls.now)")
    let allowing = AsyncPolicy(allow: true)
    let allowedSession = fresh({ $0.timeoutIntervalForRequest = 3 }, allowing)
    defer { allowedSession.finishTasksAndInvalidate() }
    allowedSession.dataTask(with: url("/status?code=200")).resume()
    for _ in 0..<300 where !allowing.calls.now.contains("completed 0") { try await Task.sleep(for: .milliseconds(10)) }
    try await expect(allowing.calls.now == ["response 200", "received body", "completed 0"], "\(allowing.calls.now)")
    return "cross-host redirect vetoes, no destination authorization, delayed allow and cancel, bytes"
}
#endif

check("slow-reader") {
    let (bytes, _) = try await URLSession.shared.bytes(from: url("/big?n=30000000"))
    var iterator = bytes.makeAsyncIterator()
    _ = try await iterator.next()
    try await Task.sleep(for: .milliseconds(300))
    try await expect(bytes.task.countOfBytesReceived < 2_000_000, "read ahead: \(bytes.task.countOfBytesReceived)")
    var count = 1, isRight = true
    while let byte = try await iterator.next() { isRight = isRight && byte == UInt8(truncatingIfNeeded: count); count += 1 }
    try await expect(count == 30_000_000 && isRight, "\(count) \(isRight)")
    return "30 MB, never more than asked for"
}
check("dropped-stream") {
    let task: URLSessionDataTask
    do { task = try await URLSession.shared.bytes(from: url("/stream?n=100&ms=100")).0.task }
    try await Task.sleep(for: .milliseconds(50))
    try await expect(task.state != .running, "\(task.state)")
    return "a stream that nobody reads stops"
}
check("gzip") {
    let (data, response) = try await URLSession.shared.data(from: url("/gzip"))
    try await expect(data.count == 12000 && response.expectedContentLength >= -1, "\(data.count)")
    try await expect(text(try await URLSession.shared.data(from: url("/deflate")).0) == "raw deflate", "deflate")
    let cut = try await URLSession.shared.data(from: url("/cut-gzip")).0
    try await expect(cut.count > 10000 && cut.count < 12000, "\(cut.count)")
    let brotli = await failure { _ = try await URLSession.shared.data(from: url("/encoded?as=br")) }
    try await expect(brotli == .cannotDecodeRawData, "\(String(describing: brotli))")
    try await expect(text(try await URLSession.shared.data(from: url("/encoded?as=utf-8")).0) == "encoded", "not a packing")
    // 100 KB that become 100 MB.
    let (bytes, _) = try await URLSession.shared.bytes(from: url("/zeros?n=100000000"))
    var iterator = bytes.makeAsyncIterator()
    _ = try await iterator.next()
    try await Task.sleep(for: .milliseconds(200))
    let held = bytes.task.countOfBytesReceived
    #if os(Windows)
    // Apple's reads some ten MB ahead.
    try await expect(held < 5_000_000, "\(held) bytes for a reader of one")
    #endif
    return "gzip, deflate, cut off, not br, \(held) bytes of 100 MB for a reader of one"
}
check("redirect") {
    let session = fresh()
    var request = URLRequest(url: url("/redirect?n=3"))
    request.httpMethod = "POST"
    request.httpBody = Data("x".utf8)
    request.setValue("secret", forHTTPHeaderField: "Authorization")
    var (data, response) = try await session.data(for: request)
    try await expect(text(data).hasPrefix("GET /echo") && response.url?.path == "/echo" && !text(data).contains("secret"), text(data))
    try await expect(text(data).contains("hop3=1") && text(data).contains("hop0=1"), "cookies of the way: \(text(data))")
    request.url = url("/redirect?n=2&code=307")
    (data, _) = try await session.data(for: request)
    try await expect(text(data).hasPrefix("POST /echo") && text(data).hasSuffix("\nx"), text(data))
    request.url = url("/redirect-away")
    (data, _) = try await session.data(for: request)
    try await expect(!text(data).contains("secret"), text(data))
    let loop = await failure { _ = try await session.data(from: url("/loop")) }
    try await expect(loop == .httpTooManyRedirects, "\(String(describing: loop))")
    let stop = Recorder()
    stop.follow = { _ in nil }
    (data, response) = try await session.data(for: URLRequest(url: url("/redirect?n=1")), delegate: stop)
    try await expect((response as! HTTPURLResponse).statusCode == 302 && text(data) == "moved" && stop.calls.now == ["redirect 302"], "\(stop.calls.now)")
    return "302, 307, other server, loop, stopped"
}
check("redirect-changed") {
    var request = URLRequest(url: url("/to?code=307&to=/echo"))
    request.httpMethod = "POST"
    request.httpBody = Data("first".utf8)
    let recorder = Recorder()
    recorder.follow = { var next = $0; next.httpBody = Data("second".utf8); return next }
    var answer = text(try await URLSession.shared.data(for: request, delegate: recorder).0)
    try await expect(answer.hasPrefix("POST /echo") && answer.hasSuffix("\nsecond") && answer.lowercased().contains("content-length: 6\n"), answer)
    recorder.follow = { var next = $0; next.httpBody = nil; return next }
    answer = text(try await URLSession.shared.data(for: request, delegate: recorder).0)
    try await expect(answer.hasPrefix("POST /echo") && answer.lowercased().contains("content-length: 0") && !answer.contains("first"), answer)
    let file = await failure { _ = try await URLSession.shared.data(from: url("/to?to=file:///etc/hosts")) }
    try await expect(file == .noPermissionsToReadFile, "\(String(describing: file))")
    let other = await failure { _ = try await URLSession.shared.data(from: url("/to?to=gopher://x/")) }
    try await expect(other == .unsupportedURL, "\(String(describing: other))")
    #if os(Windows)
    // Apple's sends the headers of the session to every server.
    let session = fresh { $0.httpAdditionalHeaders = ["Authorization": "secret", "X-Other": "other"] }
    let here = text(try await session.data(from: url("/to?to=/echo")).0), away = text(try await session.data(from: url("/redirect-away")).0)
    try await expect(here.contains("secret") && here.contains("other") && !away.contains("secret") && away.contains("other"), "\(here) \(away)")
    #endif
    return "another body, no body, never a file, the session's secrets stay"
}
check("redirect-late") {
    #if os(Windows) || os(Linux) || os(Android)
    // The bridge must leave a suspension owned by the delegate intact.
    let recorder = Recorder(), session = fresh({ _ in }, recorder)
    recorder.onRedirect = { $0.suspend() }
    let task = session.dataTask(with: url("/to?to=/echo"))
    task.resume()
    try await Task.sleep(for: .milliseconds(300))
    try await expect(recorder.calls.now == ["redirect 302"] && task.state == .suspended, "\(recorder.calls.now) \(task.state)")
    task.resume()
    try await recorder.end(session)
    try await expect(recorder.calls.now == ["redirect 302", "response 200", "end 0", "invalid"], "\(recorder.calls.now)")
    #endif

    let ledger = fresh { $0.timeoutIntervalForRequest = 3 }
    defer { ledger.finishTasksAndInvalidate() }
    func targetHits() async throws -> Int {
        let (data, response) = try await ledger.data(from: url("/policy-ledger"))
        let counts = text(data).split(separator: " ").compactMap { Int($0) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, counts.count == 3 else {
            throw Failed(description: "could not read the redirect target ledger")
        }
        return counts[1]
    }

    let target = url("/policy-target")
    let source = url("/to?to=\(target.absoluteString)")
    let beforeControl = try await targetHits()
    let (control, _) = try await ledger.data(from: target)
    let hitsBefore = try await targetHits()
    try await expect(text(control) == "reachable" && hitsBefore == beforeControl + 1,
                     "the redirect target did not count the control request")
    // A cancelled callback alone does not prove the target was never reached.
    let rounds = 100
    var invalidCallbacks: [String] = []
    for round in 1...rounds {
        let recorder = Recorder(), session = fresh({ $0.timeoutIntervalForRequest = 3 }, recorder)
        recorder.onRedirect = { $0.cancel() }
        let proposedTarget = Box<URL?>(nil)
        recorder.follow = { proposal in
            proposedTarget.with { $0 = proposal.url }
            return proposal
        }
        session.dataTask(with: source).resume()
        // Let task cancellation produce the completion before invalidating the session.
        let deadline = ContinuousClock.now + .seconds(4)
        while !recorder.calls.now.contains(where: { $0.hasPrefix("end ") }) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try await recorder.end(session)
        let calls = recorder.calls.now
        if proposedTarget.now != target || calls != ["redirect 302", "end -999", "invalid"] {
            invalidCallbacks.append("round \(round) target matched \(proposedTarget.now == target) \(calls)")
        }
    }
    let hits = try await targetHits() - hitsBefore
    try await expect(invalidCallbacks.isEmpty,
                     "\(invalidCallbacks.count)/\(rounds) rounds had invalid callbacks: \(Array(invalidCallbacks.prefix(3)))")
    #if canImport(Darwin)
    // The native comparison can send the approved request before cancel()
    // takes effect. HostNet also guarantees that it never reaches the target.
    return "\(rounds) native cancellation callbacks, \(hits) requests reached the redirect target"
    #else
    try await expect(hits == 0, "\(hits) requests reached the redirect target after cancellation")
    return "\(rounds) redirect cancellations completed once without reaching the server target"
    #endif
}
check("cookies") {
    let session = fresh(), other = fresh(), never = fresh { $0.httpCookieAcceptPolicy = .never }
    for session in [session, never] { _ = try await session.data(from: url("/cookies")) }
    let has = text(try await session.data(from: url("/echo")).0)
    try await expect(has.contains("a=1") && has.contains("b=2"), has)
    // Apple's keeps cookies in an ephemeral session also with `.never`.
    #if os(Windows)
    let empty = [other, never]
    #else
    let empty = [other]
    #endif
    for session in empty {
        let answer = text(try await session.data(from: url("/echo")).0).lowercased()
        try await expect(!answer.contains("cookie:"), answer)
    }
    return "kept in the session, not outside, never when told"
}
check("errors") {
    func code(_ address: String, _ session: URLSession = .shared) async -> URLError.Code? { await failure { _ = try await session.data(from: URL(string: address)!) } }
    let found = [await code("http://127.0.0.1:9/"), await code("http://no-such-host.invalid/"), await code(base + "/cut"), await code(base + "/hang-up"),
                 await code("gopher://x/"), await code(base.replacingOccurrences(of: "http:", with: "https:"))]
    try await expect(found == [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .networkConnectionLost, .unsupportedURL, .secureConnectionFailed], "\(found) \(await reason(base.replacingOccurrences(of: "http:", with: "https:")))")
    do { _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:9/a")!) } catch let error as URLError {
        try await expect(error.failingURL?.path == "/a", "\(error)")
    }
    return "\(found.map { $0!.rawValue })"
}
check("timeouts") {
    let clock = ContinuousClock()
    var request = URLRequest(url: url("/delay?ms=3000"))
    request.timeoutInterval = 0.4
    let start = clock.now
    let idle = await failure { _ = try await URLSession.shared.data(for: request) }
    let idleTime = clock.now - start
    try await expect(idle == .timedOut && idleTime > .milliseconds(390) && idleTime < .milliseconds(900), "\(String(describing: idle)) after \(idleTime)")
    // Something moves all the time, so only the limit for the whole request counts.
    let session = fresh { $0.timeoutIntervalForRequest = 0.4; $0.timeoutIntervalForResource = 1.6 }
    let ok = try await session.data(from: url("/stream?n=8&ms=100")).0
    try await expect(ok.count > 100, "\(ok.count)")
    let total = await failure { _ = try await session.data(from: url("/stream?n=30&ms=100")) }
    try await expect(total == .timedOut, "\(String(describing: total))")
    return "idle \(idleTime), whole request"
}
#if !os(Windows)
check("release-delegate") {
    let calls: Box<[String]>
    weak var held: Recorder?
    let session: URLSession
    do {
        let policy = Recorder()
        calls = policy.calls
        held = policy
        session = URLSession(configuration: .ephemeral, delegate: policy, delegateQueue: nil)
    }
    try await expect(held != nil, "delegate released before invalidation")
    _ = try await session.data(from: url("/echo"))
    session.finishTasksAndInvalidate()
    for _ in 0..<150 where held != nil { try await Task.sleep(for: .milliseconds(10)) }
    let released = held == nil
    withExtendedLifetime(session) {}
    try await expect(released && calls.now == ["invalid"], "released \(released), calls \(calls.now)")
    return "a retained invalid session releases its delegate"
}
check("decision-cancel") {
    var failures: [String] = []
    for mode in ["stream", "buffered", "task"] {
        let delegate = Recorder(), session = fresh({ _ in }, delegate)
        delegate.deferDecision = true
        let task = session.dataTask(with: url(mode == "buffered" ? "/echo" : "/stream?n=12&ms=60"))
        task.resume()
        let allow = try await delegate.takeDecision()
        // The short reply can finish on the wire before the decision.
        if mode == "buffered" { try await Task.sleep(for: .milliseconds(50)) }
        if mode == "task" {
            task.cancel()
            session.finishTasksAndInvalidate()
        } else { session.invalidateAndCancel() }
        try await Task.sleep(for: .milliseconds(50))
        let ended = delegate.done.now
        allow(.allow)
        for _ in 0..<250 where !delegate.done.now { try await Task.sleep(for: .milliseconds(10)) }
        if ended || delegate.calls.now != ["response 200", "end -999", "invalid"] || !delegate.data.now.isEmpty {
            failures.append("\(mode) ended early \(ended), \(delegate.calls.now), bytes \(delegate.data.now.count)")
        }
    }
    try await expect(failures.isEmpty, failures.joined(separator: ", "))
    return "late approval cannot release bytes after cancellation"
}
check("decision-order") {
    let delegate = Recorder(), session = fresh({ _ in }, delegate)
    delegate.deferDecision = true
    session.dataTask(with: url("/echo")).resume()
    session.finishTasksAndInvalidate()
    let allow = try await delegate.takeDecision()
    try await Task.sleep(for: .milliseconds(50))
    delegate.note("answer")
    allow(.allow)
    for _ in 0..<250 where !delegate.done.now { try await Task.sleep(for: .milliseconds(10)) }
    let calls = delegate.calls.now
    try await expect(calls == ["response 200", "answer", "end 0", "invalid"] && !delegate.data.now.isEmpty, "\(calls)")
    return "finish waits for the response decision, body and task completion"
}
check("owned-callbacks") {
    let policy = Recorder(), queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    let session = URLSession(configuration: .ephemeral, delegate: nil, delegateQueue: queue)
    defer { session.finishTasksAndInvalidate() }
    let request = URLRequest(url: url("/redirect"))
    _ = try await session.data(for: request, delegate: policy)
    let file = try await session.download(for: request, delegate: policy).0
    try FileManager.default.removeItem(at: file)
    var post = request
    post.httpMethod = "POST"
    _ = try await session.upload(for: post, from: Data("sample".utf8), delegate: policy)
    let (bytes, _) = try await session.bytes(for: request, delegate: policy)
    for try await _ in bytes {}
    let calls = policy.redirectContext.now
    let correctSession = calls.filter { $0.0 == ObjectIdentifier(session) }.count
    let correctQueue = calls.filter { $0.1 == ObjectIdentifier(queue) }.count
    try await expect(calls.count == 4 && correctSession == 4 && correctQueue == 4,
                     "\(calls.count) redirects, \(correctSession) on owner, \(correctQueue) on delegate queue")
    return "the task delegate receives its own session and queue on all four redirects"
}
check("owned-identities") {
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (a, _) = try await session.bytes(from: url("/stream?n=12&ms=60"))
    let (b, _) = try await session.bytes(from: url("/stream?n=12&ms=60"))
    let tasks = await withCheckedContinuation { done in
        session.getTasksWithCompletionHandler { data, _, _ in done.resume(returning: data) }
    }
    let ids = [a.task.taskIdentifier, b.task.taskIdentifier]
    try await expect(Set(ids).count == 2 && tasks.contains { $0 === a.task } && tasks.contains { $0 === b.task },
                     "stream identifiers \(ids), \(tasks.count) listed data tasks")
    return "distinct identifiers for both streams in the session"
}
check("owned-finish") {
    let owner = Recorder(), policy = Recorder()
    let session = URLSession(configuration: .ephemeral, delegate: owner, delegateQueue: nil)
    let (file, response) = try await session.download(from: url("/redirect"), delegate: policy)
    defer { try? FileManager.default.removeItem(at: file) }
    let contents = try Data(contentsOf: file)
    try await expect((response as? HTTPURLResponse)?.statusCode == 200 && text(contents).contains("GET /echo"),
                     "download after redirect")
    let (a, _) = try await session.bytes(from: url("/stream?n=12&ms=60"))
    let (b, _) = try await session.bytes(from: url("/stream?n=12&ms=60"))
    let tasks = await withCheckedContinuation { done in session.getAllTasks { done.resume(returning: $0) } }
    session.finishTasksAndInvalidate()
    var left = Data(), right = Data()
    for try await byte in a { left.append(byte) }
    for try await byte in b { right.append(byte) }
    for _ in 0..<100 where !owner.done.now { try await Task.sleep(for: .milliseconds(10)) }
    try await expect(tasks.contains { $0 === a.task } && tasks.contains { $0 === b.task }, "listed \(tasks.count) streams")
    try await expect(!left.isEmpty && left == right && !policy.done.now && owner.calls.now.filter({ $0 == "invalid" }).count == 1,
                     "read \(left.count), \(right.count), delegate \(policy.calls.now), owner \(owner.calls.now)")
    return "two active streams, downloaded file and one invalidation"
}
check("owned-stream") {
    let session = URLSession(configuration: .ephemeral)
    let (bytes, _) = try await session.bytes(from: url("/stream?n=12&ms=60"))
    let tasks = await withCheckedContinuation { done in session.getAllTasks { done.resume(returning: $0) } }
    let visible = tasks.contains { $0 === bytes.task }
    session.invalidateAndCancel()
    let code = await failure { for try await _ in bytes {} }
    try await expect(visible && code == .cancelled, "listed \(visible), error \(String(describing: code))")
    return "the session lists and cancels its byte stream"
}
check("owned-requests") {
    var failed: [String] = []
    for kind in ["data", "download", "upload"] {
        let observer = Recorder(), policy = Recorder()
        let session = URLSession(configuration: .ephemeral, delegate: observer, delegateQueue: nil)
        policy.onRedirect = { _ in session.invalidateAndCancel() }
        let request = URLRequest(url: url("/to?to=/delay?ms=200"))
        let code = await failure {
            switch kind {
            case "download":
                let file = try await session.download(for: request, delegate: policy).0
                try? FileManager.default.removeItem(at: file)
            case "upload":
                var post = request
                post.httpMethod = "POST"
                _ = try await session.upload(for: post, from: Data("sample".utf8), delegate: policy)
            default: _ = try await session.data(for: request, delegate: policy)
            }
        }
        for _ in 0..<100 where !observer.done.now { try await Task.sleep(for: .milliseconds(10)) }
        policy.onRedirect = { _ in }
        if code != .cancelled || observer.calls.now.filter({ $0 == "invalid" }).count != 1 || policy.done.now {
            failed.append("\(kind) \(String(describing: code)), session \(observer.calls.now), task \(policy.calls.now)")
        }
    }
    try await expect(failed.isEmpty, failed.joined(separator: ", "))
    return "session cancellation reaches data, download and upload with a task delegate"
}
#endif

check("cancel") {
    let clock = ContinuousClock()
    let work = Task { try await URLSession.shared.data(from: url("/delay?ms=5000")) }
    try await Task.sleep(for: .milliseconds(100))
    let start = clock.now
    work.cancel()
    let code = await failure { _ = try await work.value }
    try await expect(code == .cancelled && clock.now - start < .milliseconds(100), "\(String(describing: code)) \(clock.now - start)")
    let early = Task { withUnsafeCurrentTask { $0?.cancel() }; return try await URLSession.shared.data(from: url("/echo")) }
    let earlyCode = await failure { _ = try await early.value }
    try await expect(earlyCode == .cancelled, "\(String(describing: earlyCode))")
    let stream = Task { for try await _ in try await URLSession.shared.bytes(from: url("/stream?n=100&ms=100")).0 {} }
    try await Task.sleep(for: .milliseconds(150))
    stream.cancel()
    let streamCode = await failure { try await stream.value }
    try await expect(streamCode == .cancelled, "\(String(describing: streamCode))")
    return "waiting, before the start, while streaming"
}
check("suspend") {
    let recorder = Recorder(), session = fresh({ _ in }, recorder)
    let task = session.dataTask(with: url("/stream?n=6&ms=50"))
    recorder.onData = { if recorder.data.now.count < 60 { $0.suspend() } }
    task.resume()
    try await Task.sleep(for: .milliseconds(500))
    let held = recorder.data.now.count
    try await expect(task.state == .suspended && held > 0, "\(task.state) \(held)")
    task.resume()
    try await Task.sleep(for: .milliseconds(50))
    while task.state == .suspended { task.resume(); try await Task.sleep(for: .milliseconds(20)) }
    try await recorder.end(session)
    try await expect(recorder.data.now.count > held && recorder.calls.now == ["response 200", "end 0", "invalid"], "\(recorder.calls.now)")
    return "nothing comes while suspended"
}
check("delegate") {
    var recorder = Recorder(), session = fresh({ _ in }, recorder)
    session.dataTask(with: url("/redirect?n=0")).resume()
    session.downloadTask(with: url("/big?n=200000")).resume()
    try await recorder.end(session)
    try await expect(Set(recorder.calls.now) == ["redirect 302", "response 200", "end 0", "wrote 200000", "file 200000", "invalid"] && recorder.calls.now.last == "invalid", "\(recorder.calls.now)")
    recorder = Recorder()
    recorder.disposition = .cancel
    session = fresh({ _ in }, recorder)
    session.dataTask(with: url("/big?n=200000")).resume()
    try await recorder.end(session)
    try await expect(recorder.calls.now == ["response 200", "end -999", "invalid"], "\(recorder.calls.now)")
    recorder = Recorder()
    session = fresh({ _ in }, recorder)
    session.dataTask(with: url("/delay?ms=5000")).resume()
    session.invalidateAndCancel()
    for _ in 0..<100 where !recorder.done.now { try await Task.sleep(for: .milliseconds(10)) }
    try await expect(recorder.calls.now == ["end -999", "invalid"], "\(recorder.calls.now)")
    return "order of the calls, disposition, invalidate"
}
check("download") {
    let (file, _) = try await URLSession.shared.download(from: url("/big?n=1000000"))
    try await expect(try Data(contentsOf: file).count == 1_000_000, "size")
    try FileManager.default.removeItem(at: file)
    let seen: (URL?, Int) = await withCheckedContinuation { done in
        URLSession.shared.downloadTask(with: url("/big?n=5000")) { file, _, _ in
            done.resume(returning: (file, file.flatMap { try? Data(contentsOf: $0).count } ?? -1))
        }.resume()
    }
    guard let result = seen.0 else { throw Failed(description: "missing completion file") }
    defer { try? FileManager.default.removeItem(at: result) }
    let delegate = Recorder(), session = fresh({ _ in }, delegate)
    session.downloadTask(with: url("/big?n=5000")).resume()
    try await delegate.end(session)
    guard let location = delegate.downloadURL.now else { throw Failed(description: "missing delegate file") }
    defer { try? FileManager.default.removeItem(at: location) }
    // The system can finish removing its files just after invalidation.
    for _ in 0..<100 {
        if !FileManager.default.fileExists(atPath: result.path) && !FileManager.default.fileExists(atPath: location.path) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let handlerKept = FileManager.default.fileExists(atPath: result.path)
    let delegateKept = FileManager.default.fileExists(atPath: location.path)
    try await expect(seen.1 == 5000 && delegate.calls.now.contains("file 5000") && !handlerKept && !delegateKept,
                     "handler file stayed \(handlerKept), delegate file stayed \(delegateKept), \(delegate.calls.now)")
    return "async keeps its file, handler and delegate release theirs on return"
}
#if !os(Windows)
check("moved-download") {
    let delegate = Recorder(), session = fresh({ _ in }, delegate)
    let saved = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: saved) }
    let source = Box<URL?>(nil)
    session.downloadTask(with: url("/big?n=5000")) { file, _, _ in
        guard let file else { return }
        do {
            try FileManager.default.moveItem(at: file, to: saved)
            try Data("another".utf8).write(to: file)
            source.with { $0 = file }
        } catch { print(error) }
    }.resume()
    try await delegate.end(session)
    guard let original = source.now else { throw Failed(description: "file move failed") }
    defer { try? FileManager.default.removeItem(at: original) }
    try await expect(try Data(contentsOf: original) == Data("another".utf8) && Data(contentsOf: saved).count == 5000,
                     "a moved file or replacement was removed")
    return "the recipient can move the download and reuse its old name"
}
#endif
#if os(Linux)
if let trial = CommandLine.arguments.first(where: { $0.hasPrefix("partial=") }) {
    check("partial") { try await checkPartialDownload(String(trial.dropFirst(8))) }
}
#endif
#if os(Linux) || os(Android)
func raceRedirects(suspending: Bool) async throws -> String {
    // Every request reaches the redirect decision. Race approval against a
    // separate thread, with a slow target so success cannot win by accident.
    let count = 600
    let recorder = Recorder()
    let session = fresh({ _ in }, recorder)
    let redirects = Box<Set<Int>>([])
    recorder.onRedirect = { task in
        _ = redirects.with { $0.insert(task.taskIdentifier) }
        DispatchQueue.global().async { task.cancel() }
        if suspending { task.suspend() }
    }
    let source = url("/to?to=/delay?ms=1500")
    for index in 0..<count {
        if suspending || index.isMultiple(of: 2) { session.downloadTask(with: source).resume() }
        else { session.dataTask(with: source).resume() }
        if index % 12 == 11 { try await Task.sleep(for: .milliseconds(2)) }
    }
    try await recorder.end(session)
    let calls = recorder.calls.now
    let cancelled = calls.filter { $0 == "end -999" }.count
    try await expect(redirects.now.count == count && cancelled == count &&
                     Set(recorder.completions.now) == redirects.now &&
                     calls.filter { $0 == "redirect 302" }.count == count &&
                     calls.count == 2 * count + 1 && calls.last == "invalid",
                     "\(redirects.now.count) redirected, \(cancelled) cancelled, \(calls.count) callbacks")
    return "\(count) approvals raced with cancellation on another thread"
}
check("redirect-race") { try await raceRedirects(suspending: false) }
check("download-controls") {
    let result = try await raceRedirects(suspending: true)
    // Invalidation can also cancel the native transport directly.
    for _ in 0..<30 {
        let recorder = Recorder(), session = fresh({ _ in }, recorder)
        recorder.onRedirect = { [weak session] task in
            guard let session else { return }
            DispatchQueue.global().async { session.invalidateAndCancel() }
            task.suspend()
            task.resume()
        }
        session.downloadTask(with: url("/to?to=/delay?ms=1500")).resume()
        let deadline = ContinuousClock.now + .seconds(4)
        while !recorder.done.now && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try await expect(recorder.calls.now == ["redirect 302", "end -999", "invalid"], "\(recorder.calls.now)")
    }
    return result + ", 30 invalidations raced with suspension and resumption"
}
#endif
check("cancel-race") {
    // Cancelled at any moment: each task ends once, nothing comes after its end, no file stays.
    func files() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("Download_") }.count }
    let before = files(), ended = Box<[Int: Int]>([:]), late = Box(0)
    final class Counter: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let ended: Box<[Int: Int]>, late: Box<Int>, done = Box(false)
        init(_ ended: Box<[Int: Int]>, _ late: Box<Int>) { (self.ended, self.late) = (ended, late) }
        func see(_ task: URLSessionTask) { if ended.now[task.taskIdentifier] != nil { late.with { $0 += 1 } } }
        func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) { done.with { $0 = true } }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) { see(task); completionHandler(request) }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) { see(downloadTask) }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) { see(downloadTask) }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { ended.with { $0[task.taskIdentifier, default: 0] += 1 } }
    }
    let counter = Counter(ended, late), session = fresh({ _ in }, counter)
    for index in 0..<600 {
        let task = session.downloadTask(with: url(index % 2 == 0 ? "/big?n=100000" : "/redirect?n=1"))
        task.resume()
        Thread.detachNewThread { Thread.sleep(forTimeInterval: Double(index % 40) / 10000); task.cancel() }
        if index % 6 == 5 { try await Task.sleep(for: .milliseconds(2)) }
    }
    session.finishTasksAndInvalidate()
    for _ in 0..<1000 where !counter.done.now { try await Task.sleep(for: .milliseconds(10)) }
    try await expect(counter.done.now && ended.now.count == 600 && ended.now.values.allSatisfy { $0 == 1 }, "\(ended.now.count) ended, \(late.now) late")
    #if os(Windows)
    // Apple's can make a call after the end.
    try await expect(late.now == 0, "\(late.now) late")
    try await expect(files() == before, "\(files() - before) files stay")
    #endif
    return "600 downloads"
}
check("connections") {
    func numbers() async throws -> [Int] { text(try await fresh().data(from: url("/connections")).0).split(separator: " ").map { Int($0)! } }
    let session = fresh { $0.httpMaximumConnectionsPerHost = 4 }
    let before = try await numbers()
    for _ in 0..<10 { _ = try await session.data(from: url("/redirect?n=2")) }
    let one = try await numbers()
    try await expect(one[0] - before[0] <= 4, "\(one[0] - before[0] - 1) connections for 40 requests in a row")
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<40 { group.addTask { _ = try await session.data(from: url("/delay?ms=20")) } }
        try await group.waitForAll()
    }
    let many = try await numbers()
    try await expect(many[0] - one[0] <= 5, "\(many[0] - one[0] - 1) connections, the limit is 4")
    return "one connection is used again, the limit holds"
}
check("protocol-class") {
    let session = fresh { $0.protocolClasses = [Stub.self] }
    let (data, response) = try await session.data(from: URL(string: "https://stub.test/")!)
    try await expect(text(data) == "a\nb\n" && (response as! HTTPURLResponse).statusCode == 201, text(data))
    var lines: [String] = []
    for try await line in try await session.bytes(from: URL(string: "https://stub.test/")!).0.lines { lines.append(line) }
    try await expect(lines == ["a", "b"], "\(lines)")
    try await expect(text(try await session.data(from: url("/deflate")).0) == "raw deflate", "others go to the network")
    for (idle, whole) in [(0.5, 5.0), (5.0, 0.5)] {
        let silent = fresh { $0.protocolClasses = [Silent.self]; $0.timeoutIntervalForRequest = idle; $0.timeoutIntervalForResource = whole }
        let clock = ContinuousClock(), start = clock.now
        let code = await failure { _ = try await silent.data(from: URL(string: "https://silent.test/")!) }
        try await expect(code == .timedOut && clock.now - start < .seconds(2.5), "\(String(describing: code)) after \(clock.now - start)")
    }
    return "a URLProtocol of the app answers, a silent one ends at both limits"
}
check("no-answer") {
    // A class of the app that never says what the answer is. Without `async` that is an end like any other, as Apple's has it.
    let recorder = Recorder(), session = fresh({ $0.protocolClasses = [Headless.self] }, recorder), address = URL(string: "https://headless.test/")!
    session.dataTask(with: address).resume()
    session.dataTask(with: address) { data, response, error in recorder.note("\(data?.count ?? -1) \(response == nil) \(error == nil)") }.resume()
    try await recorder.end(session)
    try await expect(recorder.calls.now.sorted() == ["0 true true", "end 0", "invalid"], "\(recorder.calls.now)")
    #if os(Windows)
    // With `async` there must be an answer or an error. Apple's `data` and `download` crash here, `bytes` throws.
    let other = fresh { $0.protocolClasses = [Headless.self] }
    for path in ["/", "/data"] {
        let address = URL(string: "https://headless.test\(path)")!
        func code(_ work: @escaping @Sendable () async throws -> Void) async -> String? { await within(.seconds(3)) { "\(await failure(work)?.rawValue ?? 0)" } }
        let found = [await code { for try await _ in try await other.bytes(from: address).0 {} }, await code { _ = try await other.data(from: address) },
                     await code { _ = try await other.download(from: address) }]
        try await expect(found == ["-1011", "-1011", "-1011"], "\(path) \(found.map { $0 ?? "no end" })")
    }
    #endif
    return "an end without an error, or an error where an answer must be"
}
check("no-network") {
    let recorder = Recorder(), session = fresh({ $0.waitsForConnectivity = true; $0.timeoutIntervalForResource = 1.2 }, recorder)
    session.dataTask(with: URL(string: "http://no-such-host.invalid/")!).resume()
    try await recorder.end(session)
    try await expect(recorder.calls.now.first == "waiting" && recorder.calls.now.suffix(2) == ["end -1001", "invalid"], "\(recorder.calls.now)")
    return "waits, says so, gives up at the limit"
}
check("file") {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).txt")
    try Data("in a file".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    try await expect(text(try await URLSession.shared.data(from: file).0) == "in a file", "content")
    let missing = await failure { _ = try await URLSession.shared.data(from: file.appendingPathExtension("no")) }
    try await expect(missing == .fileDoesNotExist, "\(String(describing: missing))")
    #if os(Windows)
    // Apple's gives a list of the folder.
    let folder = await failure { _ = try await URLSession.shared.data(from: file.deletingLastPathComponent()) }
    try await expect(folder == .fileIsDirectory, "\(String(describing: folder))")
    #endif
    return "file URL, folder, no file"
}
if isOnline {
    check("https") {
        func code(_ host: String) async -> URLError.Code? { await failure { _ = try await URLSession.shared.data(from: URL(string: "https://\(host)/")!) } }
        let (_, response) = try await URLSession.shared.data(from: URL(string: "https://example.com/")!)
        try await expect((response as! HTTPURLResponse).statusCode == 200, "\(response)")
        let found = [await code("self-signed.badssl.com"), await code("untrusted-root.badssl.com"), await code("wrong.host.badssl.com"), await code("expired.badssl.com")]
        try await expect(found == Array(repeating: .serverCertificateUntrusted, count: 4), "\(found)")
        let trace = text(try await URLSession.shared.data(from: URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!).0)
        try await expect(!trace.contains("http=http/1"), "\(trace.split(separator: "\n").filter { $0.hasPrefix("http=") })")
        return "system certificates, bad ones are refused, HTTP/2"
    }
    check("shared-connection") {
        // Over HTTP/2: suspended downloads may not stop another one on their connection.
        let address = URL(string: "https://cdn.jsdelivr.net/npm/typescript@5.4.5/lib/typescript.js")!
        var held: [URLSession.AsyncBytes] = []
        for _ in 0..<8 {
            let (bytes, _) = try await URLSession.shared.bytes(from: address)
            var iterator = bytes.makeAsyncIterator()
            _ = try await iterator.next()
            held.append(bytes)
        }
        // The server sends ahead until it may not any more.
        try await Task.sleep(for: .seconds(3))
        var request = URLRequest(url: address)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        for bytes in held { bytes.task.cancel() }
        try await expect(data.count > 9_000_000, "\(data.count) \(response)")
        return "eight wait, the ninth gets 9 MB"
    }
}

#if os(Windows)
/// `bursts <ours|foundation> <count> <spacing in s>`: bursts of ten requests. With Foundation's own session this crashes
/// inside its runtime (0xC000001D) or loses answers. The server answers "ok" to every address.
if let place = CommandLine.arguments.firstIndex(of: "bursts") {
    let isOurs = CommandLine.arguments[place + 1] == "ours", bursts = Int(CommandLine.arguments[place + 2])!, spacing = Double(CommandLine.arguments[place + 3])!
    let good = Box(0), bad = Box(0)
    let done: @Sendable (Data?, URLResponse?, Error?) -> Void = { data, _, _ in (data == Data("ok".utf8) ? good : bad).with { $0 += 1 } }
    for burst in 0..<bursts {
        for index in 1...10 {
            DispatchQueue.global().asyncAfter(deadline: .now() + spacing * Double(index)) {
                let address = url("/delay?ms=0&id=\(burst * 10 + index)")
                if isOurs {
                    URLSession.shared.dataTask(with: address, completionHandler: done).resume()
                } else {
                    FoundationNetworking.URLSession.shared.dataTask(with: address, completionHandler: done).resume()
                }
            }
        }
        pause(burst)
    }
    for _ in 0..<50 where good.now + bad.now < bursts * 10 { try await Task.sleep(for: .milliseconds(100)) }
    print("good=\(good.now) bad=\(bad.now) of \(bursts * 10)")
    exit(good.now == bursts * 10 ? 0 : 1)
}

func pause(_ burst: Int) { Thread.sleep(forTimeInterval: 0.001 * Double(burst % 20 + 5)) }
#endif

#if os(Linux)
checkSocketTransports()
#endif
var failed = 0
let only = CommandLine.arguments.first { $0.hasPrefix("only=") }?.dropFirst(5).split(separator: ",")
let chosen = checks.filter { check in only?.contains { $0 == check.name } ?? true }
for check in chosen {
    do { print("PASS \(check.name): \(try await check.run())") } catch { failed += 1; print("FAIL \(check.name): \(error)") }
}
print("DONE \(chosen.count - failed)/\(chosen.count)")
exit(failed == 0 && !chosen.isEmpty ? 0 : 1)
