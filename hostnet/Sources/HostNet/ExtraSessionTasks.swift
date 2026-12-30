#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

/// Tracks stream and WebSocket tasks alongside Foundation's own tasks.
final class ExtraSessionTasks: @unchecked Sendable {
    struct Invalidation {
        let error: Error?
    }

    private let lock = NSLock()
    private var next = Int.max
    private var owner: URLSession?
    private var tasks: [Int: URLSessionTask] = [:]
    private var closed = false
    private var invalidation: Invalidation?

    func identifier() -> Int {
        lock.withLock {
            defer { next -= 1 }
            return next
        }
    }

    var active: [URLSessionTask] { lock.withLock { Array(tasks.values) } }

    func add(_ task: URLSessionTask, owner: URLSession) -> Bool {
        lock.withLock {
            guard !closed else { return false }
            tasks[task.taskIdentifier] = task
            self.owner = owner
            return true
        }
    }

    func close() -> [URLSessionTask] {
        lock.withLock {
            closed = true
            return Array(tasks.values)
        }
    }

    func transportEnded(_ error: Error?) -> Invalidation? {
        lock.withLock {
            invalidation = Invalidation(error: error)
            return takeInvalidation()
        }
    }

    func remove(_ task: URLSessionTask) -> Invalidation? {
        lock.withLock {
            tasks.removeValue(forKey: task.taskIdentifier)
            if tasks.isEmpty { owner = nil }
            return takeInvalidation()
        }
    }

    private func takeInvalidation() -> Invalidation? {
        guard tasks.isEmpty else { return nil }
        defer { invalidation = nil }
        return invalidation
    }
}
#endif
