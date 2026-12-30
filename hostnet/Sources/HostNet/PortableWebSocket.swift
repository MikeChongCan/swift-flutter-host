#if canImport(FoundationNetworking) && !os(Windows)
import Dispatch
import Foundation
import FoundationNetworking

public final class URLSessionWebSocketTask: FoundationNetworking.URLSessionTask, @unchecked Sendable {
    public typealias Message = FoundationNetworking.URLSessionWebSocketTask.Message
    public typealias CloseCode = FoundationNetworking.URLSessionWebSocketTask.CloseCode
    private typealias Receive = @Sendable (Result<Message, Error>) -> Void
    private typealias Completion = @Sendable (Error?) -> Void

    private weak var owner: URLSession?
    private let callbacks: OperationQueue
    private let core: SocketTaskState
    private let request: URLRequest
    private let protocols: [String]
    private let timeout: TimeInterval
    private let reader = DispatchQueue(label: "hostnet.websocket.read")
    private let writer = DispatchQueue(label: "hostnet.websocket.write")
    private let wire = NSLock()
    private let events = NSCondition()
    private var limit = 1_048_576
    private var opened = false
    private var ended = false
    private var closing = false
    private var code = CloseCode.invalid
    private var reason: Data?
    private var buffered: Message?
    private var receives: [Receive] = []
    private var pings: [Data: Completion] = [:]

    init(owner: URLSession, id: Int, request: URLRequest, protocols: [String]) {
        self.owner = owner
        callbacks = owner.delegateQueue
        core = SocketTaskState(identifier: id)
        self.request = request
        self.protocols = protocols
        timeout = request.timeoutInterval == 60 ? owner.configuration.timeoutIntervalForRequest : request.timeoutInterval
        super.init()
    }

    public override var taskIdentifier: Int { core.identifier }
    public override var state: State { core.state }
    public override var error: Error? { core.error }
    public override var originalRequest: URLRequest? { request }
    public override var currentRequest: URLRequest? { request }
    public override var response: URLResponse? { core.response }
    public override var countOfBytesSent: Int64 { core.bytesSent }
    public override var countOfBytesReceived: Int64 { core.bytesReceived }
    public override var countOfBytesExpectedToSend: Int64 { NSURLSessionTransferSizeUnknown }
    public override var countOfBytesExpectedToReceive: Int64 { NSURLSessionTransferSizeUnknown }

    public var maximumMessageSize: Int {
        get { events.withLock { limit } }
        set { events.withLock { limit = max(0, newValue) } }
    }
    public var closeCode: CloseCode { events.withLock { code } }
    public var closeReason: Data? { events.withLock { reason } }

    public override func resume() {
        if core.resume() { reader.async { [self] in readMessages() } }
    }

#if os(Android)
    func rejectBackground() {
        NSLog("Background URLSession supports downloads and file uploads")
        finish(URLError(.unsupportedURL))
    }
#endif

    public override func suspend() { core.suspend() }
    public override func cancel() { finish(URLError(.cancelled)) }

    public func send(_ message: Message, completionHandler: @escaping @Sendable (Error?) -> Void) {
        writer.async { [self] in
            do {
                try ready()
                switch message {
                case .string(let text): try sendFrame(.text, Data(text.utf8))
                case .data(let data): try sendFrame(.binary, data)
                @unknown default: throw URLError(.unsupportedURL)
                }
                callbacks.addOperation { completionHandler(nil) }
            } catch {
                callbacks.addOperation { completionHandler(error) }
                if !events.withLock({ closing }) { finish(error) }
            }
        }
    }

    public func receive(completionHandler: @escaping @Sendable (Result<Message, Error>) -> Void) {
        let result: Result<Message, Error>? = events.withLock {
            if let buffered {
                self.buffered = nil
                events.broadcast()
                return .success(buffered)
            }
            if ended { return .failure(error ?? URLError(.networkConnectionLost)) }
            receives.append(completionHandler)
            return nil
        }
        if let result { callbacks.addOperation { completionHandler(result) } }
    }

    public func send(_ message: Message) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                send(message) { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
        } onCancel: { cancel() }
    }

    public func receive() async throws -> Message {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                receive { continuation.resume(with: $0) }
            }
        } onCancel: { cancel() }
    }

    public func sendPing(pongReceiveHandler: @escaping @Sendable (Error?) -> Void) {
        writer.async { [self] in
            let ping = webSocketRandomBytes(16)
            do {
                try ready()
                let queued = events.withLock {
                    guard !ended, !closing else { return false }
                    pings[ping] = pongReceiveHandler
                    return true
                }
                guard queued else { throw URLError(.cancelled) }
            } catch {
                callbacks.addOperation { pongReceiveHandler(error) }
                return
            }
            do { try sendFrame(.ping, ping) }
            catch { finish(error); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(15)) { [weak self] in
                self?.deliverPong(ping, error: URLError(.timedOut))
            }
        }
    }

    public func cancel(with closeCode: CloseCode, reason: Data?) {
        guard webSocketCloseCodePermitted(closeCode.rawValue), reason.map({ $0.count <= 123 && String(data: $0, encoding: .utf8) != nil }) ?? true else {
            finish(URLError(.badURL))
            return
        }
        let canClose = events.withLock {
            guard opened, !ended, !closing, core.state == .running else { return false }
            closing = true
            code = closeCode
            self.reason = reason
            return true
        }
        guard canClose else {
            if !events.withLock({ closing }) { cancel() }
            return
        }
        let payload = Data([UInt8(closeCode.rawValue >> 8), UInt8(truncatingIfNeeded: closeCode.rawValue)]) + (reason ?? Data())
        writer.async { [self] in
            do { try sendFrame(.close, payload) }
            catch { finish(error) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(5)) { [weak self] in
            self?.finish(URLError(.timedOut))
        }
    }

    private func ready() throws {
        try events.withLock {
            while !opened, !ended { events.wait() }
            if ended || closing { throw error ?? URLError(.cancelled) }
        }
        try core.waitForResume()
    }

    private func readMessages() {
        do {
            try core.waitForResume()
            var stream = WebSocketReader(socket: try core.socket.get())
            let (response, selected) = try stream.upgrade(request, protocols: protocols, timeout: timeout)
            core.respond(response)
            let opening = events.withLock {
                guard !ended else { return false }
                if let owner, let policy = (delegate as? URLSessionWebSocketDelegate) ?? (owner.policy as? URLSessionWebSocketDelegate) {
                    callbacks.addOperation { [self] in policy.urlSession(owner, webSocketTask: self, didOpenWithProtocol: selected) }
                }
                opened = true
                events.broadcast()
                return true
            }
            guard opening else { return }

            var fragments = Data()
            var kind: WebSocketOpcode?
            while true {
                try core.waitForResume()
                let limit = maximumMessageSize
                let (operation, final, part) = try stream.frame(maximum: limit)
                switch operation {
                case .ping: try sendFrame(.pong, part)
                case .pong: deliverPong(part, error: nil)
                case .close:
                    try peerClosed(part)
                    return
                case .continuation, .text, .binary:
                    if operation == .continuation {
                        guard kind != nil else { throw WebSocketWireFailure() }
                    } else {
                        guard kind == nil else { throw WebSocketWireFailure() }
                        kind = operation
                    }
                    guard fragments.count <= limit - part.count else {
                        throw WebSocketWireFailure(1009, error: .dataLengthExceedsMaximum)
                    }
                    fragments.append(part)
                    core.record(part, writing: false)
                    if final {
                        if kind == .text {
                            guard let text = String(data: fragments, encoding: .utf8) else { throw WebSocketWireFailure(1007) }
                            deliver(.string(text))
                        } else {
                            deliver(.data(fragments))
                        }
                        fragments = Data()
                        kind = nil
                    }
                }
            }
        } catch let problem as WebSocketWireFailure {
            try? sendFrame(.close, Data([UInt8(problem.code >> 8), UInt8(truncatingIfNeeded: problem.code)]))
            finish(problem.error)
        } catch { finish(error) }
    }

    private func sendFrame(_ operation: WebSocketOpcode, _ data: Data) throws {
        try wire.withLock {
            if events.withLock({ ended || (closing && !operation.isControl) }) { throw URLError(.cancelled) }
            try core.socket.get().write(webSocketClientFrame(operation, payload: data), deadline: SocketDeadline(timeout))
            if !operation.isControl { core.record(data, writing: true) }
        }
    }

    private func deliver(_ message: Message) {
        let receiver: Receive? = events.withLock {
            while buffered != nil, receives.isEmpty, !ended { events.wait() }
            guard !ended else { return nil }
            if !receives.isEmpty { return receives.removeFirst() }
            buffered = message
            return nil
        }
        if let receiver { callbacks.addOperation { receiver(.success(message)) } }
    }

    private func deliverPong(_ ping: Data, error: Error?) {
        if let completion = events.withLock({ pings.removeValue(forKey: ping) }) {
            callbacks.addOperation { completion(error) }
        }
    }

    private func peerClosed(_ payload: Data) throws {
        guard payload.count != 1 else { throw WebSocketWireFailure() }
        let value = payload.count >= 2 ? Int(payload[0]) << 8 | Int(payload[1]) : 1005
        let bytes = payload.count > 2 ? Data(payload.dropFirst(2)) : nil
        guard payload.isEmpty || webSocketCloseCodePermitted(value) else { throw WebSocketWireFailure() }
        guard bytes.map({ String(data: $0, encoding: .utf8) != nil }) ?? true else { throw WebSocketWireFailure(1007) }
        let received = CloseCode(rawValue: value) ?? .invalid
        let reply = events.withLock {
            code = received
            reason = bytes
            defer { closing = true }
            return !closing
        }
        if reply { try sendFrame(.close, payload) }
        if let owner, let policy = (delegate as? URLSessionWebSocketDelegate) ?? (owner.policy as? URLSessionWebSocketDelegate) {
            callbacks.addOperation { [self] in policy.urlSession(owner, webSocketTask: self, didCloseWith: received, reason: bytes) }
        }
        finish(nil)
    }

    private func finish(_ error: Error?) {
        guard core.complete(error) else { return }
        let pending = events.withLock {
            ended = true
            events.broadcast()
            defer { receives.removeAll(); pings.removeAll() }
            return (receives, Array(pings.values))
        }
        let cause = error ?? URLError(.networkConnectionLost)
        for receiver in pending.0 { callbacks.addOperation { receiver(.failure(cause)) } }
        for ping in pending.1 { callbacks.addOperation { ping(cause) } }
        owner?.completeSocketTask(self, error: error)
    }
}
#endif
