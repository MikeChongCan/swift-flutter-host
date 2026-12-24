#if os(Windows)
import CHostNet
import FoundationNetworking

enum Body: Sendable {
    case data(Data)
    case file(URL)
}

/// Limits of one request.
struct Limits {
    var idle: TimeInterval
    var total: TimeInterval
    var waitsForNetwork: Bool
}

enum LoadEvent {
    /// The headers one by one, because a dictionary cannot hold two cookies.
    case response(URLResponse, cookies: [String])
    case data(Data)
    case sent(total: Int64, expected: Int64)
    case waiting
    case redirected(HTTPURLResponse, URLRequest)
    case ended(Error?)
}

/// One request on its way. After `response`, `redirected` and each `data` it waits for `proceed`.
/// `ended` comes once and last. No event comes after it.
protocol Load: AnyObject, Sendable {
    func start()
    func proceed()
    func cancel()
}

typealias LoadHandler = @Sendable (LoadEvent) -> Void

// MARK: In Rust

final class WireLoad: Load, @unchecked Sendable {
    private let request: OpaquePointer

    /// What Rust holds until `ended`.
    private final class Context {
        let url: URL
        let handler: LoadHandler
        init(url: URL, handler: @escaping LoadHandler) { (self.url, self.handler) = (url, handler) }
    }

    init(client: OpaquePointer, request: URLRequest, url: URL, body: Body?, limits: Limits, handler: @escaping LoadHandler) {
        let context = Unmanaged.passRetained(Context(url: url, handler: handler)).toOpaque()
        var headers = ""
        // A line break would start another header, a zero end the text.
        func oneLine(_ text: String) -> String { text.split { $0.isNewline || $0 == "\0" }.joined(separator: " ") }
        for (name, value) in request.allHTTPHeaderFields ?? [:] { headers += "\(oneLine(name)): \(oneLine(value))\n" }
        func milliseconds(_ seconds: TimeInterval) -> UInt64 { UInt64(min(max(seconds, 0.001), 3e9) * 1000) }
        func make(_ bytes: UnsafeRawBufferPointer?, _ file: UnsafePointer<CChar>?) -> OpaquePointer {
            url.absoluteString.withCString { address in
                (request.httpMethod ?? "GET").withCString { method in
                    headers.withCString { headers in
                        // An empty body has no address, but it is a body.
                        let start = bytes.map { $0.baseAddress ?? UnsafeRawPointer(address) }
                        var info = sf_http_request_info(url: address, method: method, headers: headers,
                                                        body: start?.assumingMemoryBound(to: UInt8.self), body_length: bytes?.count ?? 0, body_file: file,
                                                        idle_ms: milliseconds(limits.idle), total_ms: milliseconds(limits.total),
                                                        waits_for_network: limits.waitsForNetwork)
                        return sf_http_request_new(client, &info, WireLoad.events, context)
                    }
                }
            }
        }
        switch body {
        case .data(let data): self.request = data.withUnsafeBytes { make($0, nil) }
        case .file(let file): self.request = file.withUnsafeFileSystemRepresentation { make(nil, $0) }
        case nil: self.request = make(nil, nil)
        }
    }

    deinit { sf_http_request_free(request) }

    func start() { sf_http_request_start(request) }
    func proceed() { sf_http_request_continue(request) }
    func cancel() { sf_http_request_cancel(request) }

    private static func context(_ pointer: UnsafeMutableRawPointer?) -> Context { Unmanaged.fromOpaque(pointer!).takeUnretainedValue() }

    private static let events = sf_http_events(
        response: { pointer, status, version, headers in
            let context = WireLoad.context(pointer)
            var fields: [String: String] = [:]
            var cookies: [String] = []
            for line in String(cString: headers!).split(separator: "\n") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let name = line[..<colon].split(separator: "-", omittingEmptySubsequences: false).map(\.capitalized).joined(separator: "-")
                let value = String(line[line.index(after: colon)...].drop { $0 == " " })
                if name == "Set-Cookie" { cookies.append(value) }
                fields[name] = fields[name].map { "\($0), \(value)" } ?? value
            }
            let response = HTTPURLResponse(url: context.url, statusCode: Int(status), httpVersion: String(cString: version!), headerFields: fields)!
            context.handler(.response(response, cookies: cookies))
        },
        data: { pointer, bytes, length in WireLoad.context(pointer).handler(.data(Data(bytes: bytes!, count: length))) },
        sent: { pointer, total, expected in WireLoad.context(pointer).handler(.sent(total: total, expected: expected)) },
        waiting: { pointer in WireLoad.context(pointer).handler(.waiting) },
        ended: { pointer, result, message in
            let context = Unmanaged<Context>.fromOpaque(pointer!).takeRetainedValue()
            context.handler(.ended(URLError.from(result, String(cString: message!), for: context.url)))
        })
}

// MARK: A URLProtocol of the app, or a file

/// Gives the events of a source that does not wait, one at a time.
class PacedLoad: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: LoadHandler?
    private var events: [LoadEvent] = []
    private var isWaiting = false
    private var isDelivering = false
    private var lastMove = Date()

    init(handler: @escaping LoadHandler) { self.handler = handler }

    /// When the source has been silent for `idle` seconds. The time in which the task asks for nothing does not count. Nil after the end.
    func silentUntil(_ idle: TimeInterval) -> Date? {
        lock.withLock { handler == nil ? nil : (isWaiting || !events.isEmpty ? Date() : lastMove) + idle }
    }

    func send(_ event: LoadEvent) {
        lock.withLock { events.append(event); lastMove = Date() }
        deliver()
    }

    func proceed() {
        lock.withLock { isWaiting = false; lastMove = Date() }
        deliver()
    }

    func end(_ error: Error?) {
        lock.withLock { events = [.ended(error)]; isWaiting = false }
        deliver()
    }

    /// Only one thread delivers, so the order stays. It also takes what others add meanwhile.
    private func deliver() {
        guard lock.withLock({ defer { isDelivering = true }; return !isDelivering }) else { return }
        while true {
            let next: (LoadHandler, LoadEvent)? = lock.withLock {
                guard let handler, !isWaiting, !events.isEmpty else {
                    isDelivering = false
                    return nil
                }
                let event = events.removeFirst()
                switch event {
                case .response, .data, .redirected: isWaiting = true
                case .ended: self.handler = nil
                case .sent, .waiting: break
                }
                return (handler, event)
            }
            guard let (handler, event) = next else { return }
            handler(event)
        }
    }
}

final class ProtocolLoad: PacedLoad, Load, URLProtocolClient, @unchecked Sendable {
    private let kind: URLProtocol.Type
    private let request: URLRequest
    private var source: URLProtocol?
    /// Used on `queue` only, as `source`.
    private var isStopped = false
    private let queue = DispatchQueue(label: "hostnet.protocol")
    private let limits: Limits
    private let lastTime: Date
    /// Not `queue`: the class of the app may block that one.
    private static let clock = DispatchQueue(label: "hostnet.limits")

    init(_ kind: URLProtocol.Type, request: URLRequest, limits: Limits, handler: @escaping LoadHandler) {
        (self.kind, self.request, self.limits) = (kind, request, limits)
        lastTime = Date() + limits.total
        super.init(handler: handler)
    }

    func start() {
        queue.async {
            // Cancelled before it could start.
            if self.isStopped { return }
            let source = self.kind.init(request: self.kind.canonicalRequest(for: self.request), cachedResponse: nil, client: self)
            self.source = source
            source.startLoading()
        }
        watch()
    }

    /// The class of the app has no limits of its own.
    private func watch() {
        guard let silent = silentUntil(limits.idle) else { return }
        let rest = min(silent, lastTime).timeIntervalSinceNow
        if rest <= 0 {
            end(URLError(.timedOut, for: request.url, "the request took too long"))
            stop()
        } else {
            Self.clock.asyncAfter(deadline: .now() + rest) { [weak self] in self?.watch() }
        }
    }

    func cancel() {
        end(URLError(.cancelled, for: request.url, "cancelled"))
        stop()
    }

    private func stop() {
        queue.async {
            self.isStopped = true
            self.source?.stopLoading()
            self.source = nil
        }
    }

    func urlProtocol(_ protocol: URLProtocol, didReceive response: URLResponse, cacheStoragePolicy policy: URLCache.StoragePolicy) {
        let cookie = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Set-Cookie")
        send(.response(response, cookies: cookie.map { [$0] } ?? []))
    }
    func urlProtocol(_ protocol: URLProtocol, didLoad data: Data) { if !data.isEmpty { send(.data(data)) } }
    func urlProtocol(_ protocol: URLProtocol, wasRedirectedTo request: URLRequest, redirectResponse: URLResponse) {
        guard let response = redirectResponse as? HTTPURLResponse else { return }
        send(.redirected(response, request))
    }
    func urlProtocolDidFinishLoading(_ protocol: URLProtocol) { send(.ended(nil)); stop() }
    func urlProtocol(_ protocol: URLProtocol, didFailWithError error: Error) { send(.ended(error)); stop() }
    func urlProtocol(_ protocol: URLProtocol, cachedResponseIsValid cachedResponse: CachedURLResponse) {}
    func urlProtocol(_ protocol: URLProtocol, didReceive challenge: URLAuthenticationChallenge) {
        end(URLError(.userAuthenticationRequired, for: request.url, "authentication challenges are not supported"))
    }
    func urlProtocol(_ protocol: URLProtocol, didCancel challenge: URLAuthenticationChallenge) {}
}

final class FileLoad: PacedLoad, Load, @unchecked Sendable {
    private let url: URL

    init(url: URL, handler: @escaping LoadHandler) {
        self.url = url
        super.init(handler: handler)
    }

    func start() {
        DispatchQueue.global().async { [self] in
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                send(.response(URLResponse(url: url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil), cookies: []))
                if !data.isEmpty { send(.data(data)) }
                send(.ended(nil))
            } catch {
                var isFolder: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
                send(.ended(URLError(isFolder.boolValue ? .fileIsDirectory : exists ? .noPermissionsToReadFile : .fileDoesNotExist, for: url, error.localizedDescription)))
            }
        }
    }

    func cancel() { end(URLError(.cancelled, for: url, "cancelled")) }
}
#endif
