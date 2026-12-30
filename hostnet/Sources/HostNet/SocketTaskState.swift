#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

final class SocketTaskState: @unchecked Sendable {
    let identifier: Int
    let socket: Result<SessionSocket, Error>
    private let condition = NSCondition()
    private var suspensionCount = 1
    private var started = false
    private var ending: Result<Void, Error>?
    private var received: Int64 = 0
    private var sent: Int64 = 0
    private var answer: HTTPURLResponse?

    init(identifier: Int) {
        self.identifier = identifier
        socket = Result { try SessionSocket() }
    }

    var state: URLSessionTask.State {
        condition.withLock { ending != nil ? .completed : suspensionCount == 0 ? .running : .suspended }
    }
    var error: Error? {
        condition.withLock {
            guard case let .failure(error) = ending else { return nil }
            return error
        }
    }
    var response: URLResponse? { condition.withLock { answer } }
    var bytesReceived: Int64 { condition.withLock { received } }
    var bytesSent: Int64 { condition.withLock { sent } }

    func record(_ data: Data, writing: Bool) {
        condition.withLock {
            if writing { sent += Int64(data.count) }
            else { received += Int64(data.count) }
        }
    }

    func respond(_ response: HTTPURLResponse) { condition.withLock { answer = response } }

    /// True only for the caller responsible for starting the connection.
    func resume() -> Bool {
        condition.withLock {
            guard ending == nil, suspensionCount > 0 else { return false }
            suspensionCount -= 1
            guard suspensionCount == 0 else { return false }
            condition.broadcast()
            guard !started else { return false }
            started = true
            return true
        }
    }

    func suspend() {
        condition.withLock { if ending == nil { suspensionCount += 1 } }
    }

    func waitForResume() throws {
        try condition.withLock {
            while ending == nil, suspensionCount > 0 { condition.wait() }
            if let ending {
                try ending.get()
                throw URLError(.networkConnectionLost)
            }
        }
    }

    @discardableResult
    func complete(_ error: Error?) -> Bool {
        let done = condition.withLock {
            guard ending == nil else { return false }
            ending = error.map { .failure($0) } ?? .success(())
            condition.broadcast()
            return true
        }
        if done, case let .success(socket) = socket { socket.cancel() }
        return done
    }
}
#endif
