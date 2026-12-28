#if os(Android)
import CNetworkSupport
import Foundation

public typealias DNSServiceErrorType = Int32
public let kDNSServiceErr_PolicyDenied: Int32 = -65570

private struct NetworkEvent: Sendable {
    enum Kind: Int32 { case path = 1, started, found, lost, resolved, allowed, denied, failed }
    let kind: Kind
    let name: String?
    let value: Int32
}

/// Never give Java a pointer to a Swift object. Late callbacks after cancellation miss the registry.
private final class Registration: @unchecked Sendable {
    typealias Handler = @Sendable (NetworkEvent) -> Void
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [Int64: Handler] = [:]
    nonisolated(unsafe) private static var next: Int64 = 0
    private let id: Int64

    init(type: String? = nil, name: String? = nil, handler: @escaping Handler) {
        id = Self.lock.withLock {
            Self.next += 1
            Self.handlers[Self.next] = handler
            return Self.next
        }
        let started = cns_watch(id, type, name) { id, code, name, value in
            let handler = Registration.lock.withLock { Registration.handlers[id] }
            handler?(NetworkEvent(kind: NetworkEvent.Kind(rawValue: code) ?? .failed,
                                  name: name.map { String(cString: $0) }, value: value))
        }
        if !started { handler(NetworkEvent(kind: .failed, name: nil, value: 0)) }
    }

    deinit {
        _ = Self.lock.withLock { Self.handlers.removeValue(forKey: id) }
        cns_stop(id)
    }
}

public final class NWPathMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var registration: Registration?
    private var cancelled = false
    private var path = NWPath(.requiresConnection)
    private var handler: (@Sendable (NWPath) -> Void)?
    public var currentPath: NWPath { lock.withLock { path } }
    public var pathUpdateHandler: (@Sendable (NWPath) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    public init() {}

    public func start(queue: DispatchQueue) {
        lock.withLock {
            guard !cancelled, registration == nil else { return }
            let events = DispatchQueue(label: "NWPathMonitor", target: queue)
            registration = Registration { [weak self] event in
                events.async { [weak self] in self?.update(event) }
            }
        }
    }

    private func update(_ event: NetworkEvent) {
        if event.kind != .path { print("NWPathMonitor: unable to register the default network callback") }
        let next = NWPath(event.kind == .path && event.value == 1 ? .satisfied : .unsatisfied)
        let callback = lock.withLock {
            if !cancelled { path = next }
            return cancelled ? nil : handler
        }
        callback?(next)
    }

    public func cancel() {
        lock.withLock {
            cancelled = true
            registration = nil
            handler = nil
        }
    }
}

public final class NWBrowser: @unchecked Sendable {
    public enum Descriptor: Sendable {
        case bonjour(type: String, domain: String?)
    }

    public enum State: Equatable, Sendable {
        case setup, ready, waiting(NWError), failed(NWError), cancelled
    }

    public struct Result: Hashable, Sendable {
        public let endpoint: NWEndpoint
        public enum Change: Hashable, Sendable { case added(Result), removed(Result) }
    }

    public let descriptor: Descriptor
    public let parameters: NWParameters
    private let lock = NSLock()
    private var registration: Registration?
    private var events: DispatchQueue?
    private var current: State = .setup
    private var results = Set<Result>()
    private var stateHandler: (@Sendable (State) -> Void)?
    private var resultsHandler: (@Sendable (Set<Result>, Set<Result.Change>) -> Void)?
    public var state: State { lock.withLock { current } }
    public var browseResults: Set<Result> { lock.withLock { results } }
    public var stateUpdateHandler: (@Sendable (State) -> Void)? {
        get { lock.withLock { stateHandler } }
        set { lock.withLock { stateHandler = newValue } }
    }
    public var browseResultsChangedHandler: (@Sendable (Set<Result>, Set<Result.Change>) -> Void)? {
        get { lock.withLock { resultsHandler } }
        set { lock.withLock { resultsHandler = newValue } }
    }

    public init(for descriptor: Descriptor, using parameters: NWParameters = .tcp) {
        self.descriptor = descriptor
        self.parameters = parameters
    }

    public func start(queue: DispatchQueue) {
        lock.withLock {
            guard events == nil, current == .setup else { return }
            let events = DispatchQueue(label: "NWBrowser", target: queue)
            self.events = events
            switch descriptor {
            case let .bonjour(type, domain):
                guard Self.local(domain), !type.isEmpty else {
                    events.async { [weak self] in self?.transition(.failed(.posix(.EINVAL))) }
                    return
                }
                if parameters.includePeerToPeer { print("NWBrowser: Android Bonjour supports local IP networks only") }
                registration = Registration(type: type) { [weak self] event in
                    events.async { [weak self] in self?.update(event, type: type) }
                }
            }
        }
    }

    fileprivate static func local(_ domain: String?) -> Bool {
        ["", "local", "local."].contains(domain?.lowercased() ?? "")
    }

    private func transition(_ next: State) {
        lock.lock()
        guard current != .cancelled else { lock.unlock(); return }
        current = next
        let handler = stateHandler
        if next != .ready { registration = nil }
        lock.unlock()
        handler?(next)
    }

    private func update(_ event: NetworkEvent, type: String) {
        switch event.kind {
        case .started: transition(.ready)
        case .denied: transition(.waiting(.dns(kDNSServiceErr_PolicyDenied)))
        case .found, .lost:
            guard let name = event.name else { return }
            let item = Result(endpoint: .service(name: name, type: type, domain: "local.", interface: nil))
            lock.lock()
            guard current == .ready else { lock.unlock(); return }
            let added = event.kind == .found
            let changed = added ? results.insert(item).inserted : results.remove(item) != nil
            let handler = resultsHandler
            let snapshot = results
            lock.unlock()
            if changed { handler?(snapshot, [added ? .added(item) : .removed(item)]) }
        default: transition(.failed(.dns(event.value == 0 ? -65537 : event.value)))
        }
    }

    public func cancel() {
        lock.withLock {
            guard current != .cancelled else { return }
            current = .cancelled
            registration = nil
            results.removeAll()
            if let handler = stateHandler { events?.async { handler(.cancelled) } }
            stateHandler = nil
            resultsHandler = nil
        }
    }
}

/// Only a connection's blocking worker waits on Android's permission prompt or DNS-SD lookup.
final class AndroidLookup: @unchecked Sendable {
    private let lock = NSLock()
    private let signal = DispatchSemaphore(value: 0)
    private var reply: NetworkEvent?
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true }
        signal.signal()
    }

    private func ask(type: String, name: String? = nil) throws -> NetworkEvent {
        if lock.withLock({ cancelled }) { throw NWError.posix(.ECANCELED) }
        let registration = Registration(type: type, name: name) { [weak self] event in
            guard let self else { return }
            self.lock.withLock { self.reply = event }
            self.signal.signal()
        }
        let result = withExtendedLifetime(registration) { signal.wait(timeout: .now() + 30) }
        if lock.withLock({ cancelled }) { throw NWError.posix(.ECANCELED) }
        guard result == .success, let reply = lock.withLock({ reply }) else { throw NWError.posix(.ETIMEDOUT) }
        if reply.kind == .denied { throw NWError.dns(kDNSServiceErr_PolicyDenied) }
        return reply
    }

    func resolve(_ endpoint: NWEndpoint, udp: Bool) throws -> (String, [Data]) {
        let host: String, port: UInt16, resolved: Bool
        switch endpoint {
        case let .service(name, type, domain, interface):
            guard NWBrowser.local(domain), !type.isEmpty, interface == nil else { throw NWError.posix(.EOPNOTSUPP) }
            let reply = try ask(type: type, name: name)
            guard reply.kind == .resolved, let address = reply.name, let number = UInt16(exactly: reply.value),
                  number > 0 else { throw NWError.dns(-65538) }
            resolved = true
            host = address
            port = number
        case let .hostPort(address, number):
            resolved = false
            host = address.debugDescription
            port = number.rawValue
        default: throw NWError.posix(.EAFNOSUPPORT)
        }
        let local = host.lowercased().hasSuffix(".local") || host.lowercased().hasSuffix(".local.")
        if local { try permission() }
        let addresses = try Socket.resolve(host, port: port, udp: udp)
        if !resolved && !local && addresses.contains(where: { data in
            data.withUnsafeBytes { cns_local_address($0.baseAddress, $0.count) }
        }) { try permission() }
        return (host, addresses)
    }

    private func permission() throws {
        guard try ask(type: "").kind == .allowed else { throw NWError.posix(.EACCES) }
    }
}
#endif
