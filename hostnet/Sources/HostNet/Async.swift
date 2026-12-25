#if os(Windows)
import FoundationNetworking

/// One value that comes later, before or after somebody waits for it.
private final class Later<Value: Sendable>: @unchecked Sendable {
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

    /// The body of an answer, byte by byte, while it comes. Reading slowly slows the server down.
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

/// Holds at most one piece: the next is asked for when somebody takes it.
final class ByteStream: @unchecked Sendable {
    private let lock = NSLock()
    private let onResponse: @Sendable (Result<URLResponse, Error>) -> Void
    private var piece: Data?
    private var ending: Result<Data?, Error>?
    private var waiter: CheckedContinuation<Data?, Error>?
    var askForMore: @Sendable () -> Void = {}

    init(onResponse: @escaping @Sendable (Result<URLResponse, Error>) -> Void) { self.onResponse = onResponse }

    func begin(_ response: URLResponse) { onResponse(.success(response)) }

    func push(_ data: Data) {
        let waiter = lock.withLock { () -> CheckedContinuation<Data?, Error>? in
            defer { self.waiter = nil }
            if self.waiter == nil { piece = data }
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
                if let piece {
                    self.piece = nil
                    return .success(piece)
                }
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
