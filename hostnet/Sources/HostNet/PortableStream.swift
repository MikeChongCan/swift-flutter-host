#if canImport(FoundationNetworking) && !os(Windows)
import Dispatch
import Foundation
import FoundationNetworking

public protocol URLSessionStreamDelegate: URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, readClosedFor streamTask: URLSessionStreamTask)
    func urlSession(_ session: URLSession, writeClosedFor streamTask: URLSessionStreamTask)
}

extension URLSessionStreamDelegate {
    public func urlSession(_ session: URLSession, readClosedFor streamTask: URLSessionStreamTask) {}
    public func urlSession(_ session: URLSession, writeClosedFor streamTask: URLSessionStreamTask) {}
}

/// A TCP connection, with an optional TLS upgrade after any queued operations.
public final class URLSessionStreamTask: FoundationNetworking.URLSessionStreamTask, @unchecked Sendable {
    private weak var owner: URLSession?
    private let callbacks: OperationQueue
    private let core: SocketTaskState
    private let host: String
    private let port: Int
    private let timeout: TimeInterval
    private let io = DispatchQueue(label: "hostnet.stream")
    // These fields only change on io.
    private var connected = false
    private var secure = false
    private var readClosed = false
    private var writeClosed = false

    init(owner: URLSession, id: Int, host: String, port: Int) {
        self.owner = owner
        callbacks = owner.delegateQueue
        core = SocketTaskState(identifier: id)
        self.host = host
        self.port = port
        timeout = owner.configuration.timeoutIntervalForRequest
        super.init()
    }

    public override var taskIdentifier: Int { core.identifier }
    public override var state: State { core.state }
    public override var error: Error? { core.error }
    public override var countOfBytesSent: Int64 { core.bytesSent }
    public override var countOfBytesReceived: Int64 { core.bytesReceived }
    public override var countOfBytesExpectedToSend: Int64 { NSURLSessionTransferSizeUnknown }
    public override var countOfBytesExpectedToReceive: Int64 { NSURLSessionTransferSizeUnknown }

    public override func resume() {
        if core.resume() {
            io.async { [self] in
                do { _ = try open() }
                catch { finish(error) }
            }
        }
    }

#if os(Android)
    func rejectBackground() {
        NSLog("Background URLSession supports downloads and file uploads")
        finish(URLError(.unsupportedURL))
    }
#endif

    public override func suspend() { core.suspend() }
    public override func cancel() { finish(URLError(.cancelled)) }

    public func readData(ofMinLength minimum: Int, maxLength maximum: Int, timeout: TimeInterval,
                         completionHandler: @escaping @Sendable (Data?, Bool, Error?) -> Void) {
        io.async { [self] in
            var data = Data()
            do {
                guard minimum >= 0, maximum >= minimum else { throw URLError(.badURL) }
                let socket = try open()
                let deadline = SocketDeadline(timeout)
                while !readClosed && data.count < minimum {
                    try core.waitForResume()
                    let part = try socket.read(maximum: maximum - data.count, deadline: deadline)
                    if part.isEmpty {
                        readClosed = true
                        didClose(writing: false)
                    }
                    core.record(part, writing: false)
                    data.append(part)
                }
                let end = readClosed
                let delivered = data.isEmpty && end ? nil : data
                callbacks.addOperation { completionHandler(delivered, end, nil) }
                if readClosed && writeClosed { finish(nil) }
            } catch {
                let partial = data.isEmpty ? nil : data
                callbacks.addOperation { completionHandler(partial, false, error) }
                if (error as? URLError)?.code != .timedOut { finish(error) }
            }
        }
    }

    public func write(_ data: Data, timeout: TimeInterval, completionHandler: @escaping @Sendable (Error?) -> Void) {
        io.async { [self] in
            do {
                let socket = try open()
                guard !writeClosed else { throw URLError(.networkConnectionLost) }
                try socket.write(data, deadline: SocketDeadline(timeout))
                core.record(data, writing: true)
                callbacks.addOperation { completionHandler(nil) }
            } catch {
                callbacks.addOperation { completionHandler(error) }
                finish(error)
            }
        }
    }

    public func closeRead() { close(writing: false) }
    public func closeWrite() { close(writing: true) }

    public func startSecureConnection() {
        io.async { [self] in
            do {
                let socket = try open()
                if !secure {
                    try socket.secure(host: host, port: port, timeout: timeout)
                    secure = true
                }
            } catch { finish(error) }
        }
    }

    @available(*, unavailable, message: "URLSessionStreamTask does not support removing TLS from an open socket")
    public func stopSecureConnection() {}

    @available(*, unavailable, message: "URLSessionStreamTask uses readData and write on this platform")
    public func captureStreams() {}

    private func open() throws -> SessionSocket {
        try core.waitForResume()
        let socket = try core.socket.get()
        if !connected {
            try socket.connect(host: host, port: port, timeout: timeout)
            connected = true
        }
        return socket
    }

    private func close(writing: Bool) {
        io.async { [self] in
            do {
                let socket = try open()
                guard !(writing ? writeClosed : readClosed) else { return }
                try socket.halfClose(writing: writing)
                if writing { writeClosed = true }
                else { readClosed = true }
                didClose(writing: writing)
                if readClosed && writeClosed { finish(nil) }
            } catch { finish(error) }
        }
    }

    private func didClose(writing: Bool) {
        guard let owner, let policy = (delegate as? URLSessionStreamDelegate) ?? (owner.policy as? URLSessionStreamDelegate) else { return }
        callbacks.addOperation { [self] in
            if writing { policy.urlSession(owner, writeClosedFor: self) }
            else { policy.urlSession(owner, readClosedFor: self) }
        }
    }

    private func finish(_ error: Error?) {
        guard core.complete(error) else { return }
        io.async { [self] in owner?.completeSocketTask(self, error: error) }
    }
}
#endif
