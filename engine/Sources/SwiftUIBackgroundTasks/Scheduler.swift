import Dispatch
import Foundation

public class BGTaskRequest: NSObject, NSCopying {
    public let identifier: String
    public var earliestBeginDate: Date?

    fileprivate init(identifier: String) { self.identifier = identifier }

    public func copy(with zone: NSZone? = nil) -> Any { Request(self).value }
}

public final class BGAppRefreshTaskRequest: BGTaskRequest {
    public override init(identifier: String) { super.init(identifier: identifier) }
}

public final class BGProcessingTaskRequest: BGTaskRequest {
    public var requiresNetworkConnectivity = false
    public var requiresExternalPower = false
    public override init(identifier: String) { super.init(identifier: identifier) }
}

/// A request is mutable until submitted. The scheduler owns a snapshot.
private struct Request: Codable, Sendable {
    let identifier: String
    let processing: Bool
    let earliest: Double?
    let network: Bool
    let power: Bool

    init(_ request: BGTaskRequest) {
        identifier = request.identifier
        earliest = request.earliestBeginDate?.timeIntervalSince1970
        let work = request as? BGProcessingTaskRequest
        processing = work != nil
        network = work?.requiresNetworkConnectivity ?? false
        power = work?.requiresExternalPower ?? false
    }

    var value: BGTaskRequest {
        let request: BGTaskRequest
        if processing {
            let work = BGProcessingTaskRequest(identifier: identifier)
            work.requiresNetworkConnectivity = network
            work.requiresExternalPower = power
            request = work
        } else {
            request = BGAppRefreshTaskRequest(identifier: identifier)
        }
        request.earliestBeginDate = earliest.map(Date.init(timeIntervalSince1970:))
        return request
    }
}

public class BGTask: NSObject, @unchecked Sendable {
    public let identifier: String
    private let lock = NSLock()
    private let queue: DispatchQueue
    private var finish: (@Sendable (Bool) -> Void)?
    private var expiration: (@Sendable () -> Void)?
    private var expiredBeforeHandler = false

    fileprivate init(_ identifier: String, queue: DispatchQueue, finish: @escaping @Sendable (Bool) -> Void) {
        self.identifier = identifier
        self.queue = queue
        self.finish = finish
    }

    public var expirationHandler: (@Sendable () -> Void)? {
        get { lock.withLock { expiration } }
        set {
            let fire = lock.withLock {
                if finish != nil { expiration = newValue }
                if expiredBeforeHandler && newValue != nil {
                    expiredBeforeHandler = false
                    return true
                }
                return false
            }
            if fire, let newValue { queue.async(execute: newValue) }
        }
    }

    public func setTaskCompleted(success: Bool) {
        let action = lock.withLock {
            defer { finish = nil; expiration = nil }
            return finish
        }
        action?(success)
    }

    fileprivate func launch(_ handler: @escaping @Sendable (BGTask) -> Void) {
        queue.async { [self] in
            guard lock.withLock({ finish != nil }) else { return }
            handler(self)
        }
    }

    fileprivate func expire(delivered: @escaping @Sendable () -> Void) {
        let action: (@Sendable () -> Void)? = lock.withLock {
            guard finish != nil else { return nil }
            finish = nil
            expiredBeforeHandler = expiration == nil
            defer { expiration = nil }
            return expiration
        }
        if let action {
            queue.async {
                action()
                delivered()
            }
        } else {
            delivered()
        }
    }
}

public final class BGAppRefreshTask: BGTask, @unchecked Sendable {}
public final class BGProcessingTask: BGTask, @unchecked Sendable {}

/// Android keeps pending requests in WorkManager. Launch registrations and
/// active tasks belong to the process and survive activity replacement.
public final class BGTaskScheduler: NSObject, @unchecked Sendable {
    public static let errorDomain = "BGTaskSchedulerErrorDomain"

    public struct Error: Swift.Error, CustomNSError, Hashable, Sendable {
        public enum Code: Int, Sendable {
            case unavailable = 1
            case tooManyPendingTaskRequests = 2
            case notPermitted = 3
            case immediateRunIneligible = 4

            public static func ~= (pattern: Code, value: any Swift.Error) -> Bool {
                let error = value as NSError
                return error.domain == BGTaskScheduler.errorDomain && error.code == pattern.rawValue
            }
        }
        public static let unavailable = Code.unavailable
        public static let tooManyPendingTaskRequests = Code.tooManyPendingTaskRequests
        public static let notPermitted = Code.notPermitted
        public static let immediateRunIneligible = Code.immediateRunIneligible
        public static var errorDomain: String { BGTaskScheduler.errorDomain }
        public var errorCode: Int { code.rawValue }
        public let code: Code
        public init(_ code: Code) { self.code = code }
    }

    public static let shared = BGTaskScheduler()

    @_spi(FlutterBackend) public enum Operation: Int32, Sendable {
        case submit = 1, pending, cancel, cancelAll, complete
    }

    @_spi(FlutterBackend) public typealias Transport = @Sendable (Operation, Data) -> Data?
    private struct Registration: Sendable {
        let queue: DispatchQueue
        let action: @Sendable (BGTask) -> Void
    }
    private struct Completion: Encodable {
        let token: String
        let success: Bool
    }

    private let lock = NSLock()
    private var transport: Transport?
    private var registrations: [String: Registration] = [:]
    private var running: [String: BGTask] = [:]

    @_spi(FlutterBackend) public func install(_ transport: @escaping Transport) {
        lock.withLock { self.transport = transport }
    }

    @discardableResult
    public func register(forTaskWithIdentifier identifier: String, using queue: DispatchQueue?,
                         launchHandler: @escaping @Sendable (BGTask) -> Void) -> Bool {
        guard !identifier.isEmpty else { return false }
        let added = lock.withLock {
            guard registrations[identifier] == nil else { return false }
            registrations[identifier] = Registration(queue: queue ?? .global(qos: .utility), action: launchHandler)
            return true
        }
        if !added { NSLog("BGTaskScheduler: the task identifier is already registered") }
        return added
    }

    private func send(_ operation: Operation, _ bytes: Data = Data()) throws -> Data {
        guard let transport = lock.withLock({ self.transport }), let response = transport(operation, bytes) else {
            throw Error(.unavailable)
        }
        if operation != .pending {
            guard response.count == 1, let code = response.first else { throw Error(.unavailable) }
            if code != 0 { throw Error(Error.Code(rawValue: Int(code)) ?? .unavailable) }
        }
        return response
    }

    public func submit(_ taskRequest: BGTaskRequest) throws {
        try submit(Request(taskRequest))
    }

    private func submit(_ snapshot: Request) throws {
        guard lock.withLock({ registrations[snapshot.identifier] != nil }) else { throw Error(.notPermitted) }
        guard snapshot.earliest?.isFinite != false else { throw Error(.notPermitted) }
        _ = try send(.submit, JSONEncoder().encode(snapshot))
    }

    public func submitTaskRequest(_ taskRequest: BGTaskRequest, completionHandler: @escaping @Sendable ((any Swift.Error)?) -> Void) {
        let snapshot = Request(taskRequest)
        DispatchQueue.global(qos: .utility).async { [self] in
            do {
                try submit(snapshot)
                completionHandler(nil)
            } catch { completionHandler(error) }
        }
    }

    public func submitTaskRequest(_ taskRequest: BGTaskRequest) async throws {
        let snapshot = Request(taskRequest)
        try await Task.detached(priority: .utility) { [self] in try submit(snapshot) }.value
    }

    private func pending(_ callback: @escaping @Sendable ([Request]) -> Void) {
        DispatchQueue.global(qos: .utility).async { [self] in
            do { callback(try JSONDecoder().decode([Request].self, from: send(.pending))) }
            catch {
                NSLog("BGTaskScheduler: pending requests unavailable")
                callback([])
            }
        }
    }

    public func getPendingTaskRequests(completionHandler: @escaping @Sendable ([BGTaskRequest]) -> Void) {
        pending { completionHandler($0.map(\.value)) }
    }

    public func pendingTaskRequests() async -> sending [BGTaskRequest] {
        let snapshots: [Request] = await withCheckedContinuation { continuation in
            pending { continuation.resume(returning: $0) }
        }
        return snapshots.map(\.value)
    }

    public func cancel(taskRequestWithIdentifier identifier: String) {
        do { _ = try send(.cancel, Data(identifier.utf8)) }
        catch { NSLog("BGTaskScheduler: cancellation failed") }
    }

    public func cancelAllTaskRequests() {
        do { _ = try send(.cancelAll) }
        catch { NSLog("BGTaskScheduler: cancellation failed") }
    }

    /// Every delivery attempt has a new token, even a retry of the same work.
    @_spi(FlutterBackend) @discardableResult
    public func launch(identifier: String, processing: Bool, token: String) -> Bool {
        guard !token.isEmpty, let registration = lock.withLock({ registrations[identifier] }) else { return false }
        let finish: @Sendable (Bool) -> Void = { [weak self] success in
            guard let self, self.lock.withLock({ self.running.removeValue(forKey: token) }) != nil else { return }
            do { _ = try self.send(.complete, JSONEncoder().encode(Completion(token: token, success: success))) }
            catch { NSLog("BGTaskScheduler: task completion unavailable") }
        }
        let task: BGTask = processing ? BGProcessingTask(identifier, queue: registration.queue, finish: finish)
            : BGAppRefreshTask(identifier, queue: registration.queue, finish: finish)
        let added = lock.withLock {
            guard running[token] == nil else { return false }
            running[token] = task
            return true
        }
        if added { task.launch(registration.action) }
        return added
    }

    @_spi(FlutterBackend) public func expire(token: String, delivered: @escaping @Sendable () -> Void = {}) {
        let task = lock.withLock { running.removeValue(forKey: token) }
        if let task { task.expire(delivered: delivered) } else { delivered() }
    }
}
