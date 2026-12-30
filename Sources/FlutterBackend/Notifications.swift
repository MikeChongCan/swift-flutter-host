import CHost
import Foundation
import _SwiftUICore

/// Notifications of the system the app runs on (`sf_notify`). Where there are none, that is reported and nothing is allowed.
final class HostNotifications: NotificationSystem, @unchecked Sendable {
    /// `answer` nil: failed. Tests replace it.
    typealias Call = @Sendable (_ operation: Int, _ text: String?) -> (code: Int32, answer: String)

    static let shared: HostNotifications = {
        let system = HostNotifications { operation, text in
            var answer = Data()
            func run(_ bytes: UnsafePointer<UInt8>?, _ count: Int) -> Int32 {
                withUnsafeMutablePointer(to: &answer) { memory in
                    sf_notify(Int32(operation), bytes, Int32(count), { memory, text, length in
                        guard let text else { return }
                        memory!.assumingMemoryBound(to: Data.self).pointee.append(text, count: Int(length))
                    }, memory)
                }
            }
            let code = text.map { text in
                // An empty array may have no address.
                let bytes = Array(text.utf8) + [0]
                return bytes.withUnsafeBufferPointer { run($0.baseAddress, bytes.count - 1) }
            } ?? run(nil, 0)
            return (code, String(decoding: answer, as: UTF8.self))
        }
        sf_notify_events { event in HostNotifications.shared.handle(event) }
        return system
    }()

    private let call: Call
    private let unsupported: @Sendable (String) -> Void
    private let lock = NSLock()
    private var changed: (@Sendable () -> Void)?
    /// Those who wait for the user's answer to the one question.
    private var asking: [@Sendable (Bool) -> Void] = []

    init(unsupported: @escaping @Sendable (String) -> Void = { UnsupportedNotes.shared.add($0) }, call: @escaping Call) {
        (self.unsupported, self.call) = (unsupported, call)
    }

    /// Nil: this system has none, or it failed. The answer of an operation without one is empty.
    @discardableResult
    private func send(_ operation: Int, _ text: String? = nil) -> String? {
        let (code, answer) = call(operation, text)
        if code == Int32(SF_SERVICE_MISSING) { unsupported("UNUserNotificationCenter") }
        if code == Int32(SF_SERVICE_FAILED) { HostLog.write("error: notifications: operation \(operation) failed") }
        return code == Int32(SF_SERVICE_DONE) ? answer : nil
    }

    private func json(_ value: some Encodable) -> String? { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } }

    private func list<Item: Decodable>(_ operation: Int) -> [Item] {
        guard let text = send(operation) else { return [] }
        do {
            return try JSONDecoder().decode([Item].self, from: Data(text.utf8))
        } catch {
            HostLog.write("error: notifications: the answer to operation \(operation) cannot be read")
            return []
        }
    }

    // MARK: NotificationSystem

    var permission: NotificationPermission {
        switch send(Int(SF_NOTIFY_STATUS)) {
        case "2": .authorized
        case "0": .notDetermined
        default: .denied
        }
    }

    func askForPermission(_ completion: @escaping @Sendable (Bool) -> Void) {
        let isFirst = lock.withLock {
            asking.append(completion)
            return asking.count == 1
        }
        guard isFirst else { return }
        // Android shows its question from the main thread.
        DispatchQueue.main.async { [self] in
            if send(Int(SF_NOTIFY_ASK)) == nil { answer(false) }
        }
    }

    private func answer(_ isAllowed: Bool) {
        let waiting = lock.withLock {
            defer { asking = [] }
            return asking
        }
        waiting.forEach { $0(isAllowed) }
    }

    /// On any thread.
    func handle(_ event: Int32) {
        switch Int(event) {
        case Int(SF_NOTIFY_EVENT_ALLOWED): answer(true)
        case Int(SF_NOTIFY_EVENT_NOT_ALLOWED): answer(false)
        default: lock.withLock { changed }?()
        }
    }

    func setCategories(_ categories: [String: [NotificationButton]]) {
        // Android leaves the others out.
        if categories.values.contains(where: { $0.count > 3 }) { unsupported("UNNotificationCategory with more than 3 actions") }
        send(Int(SF_NOTIFY_CATEGORIES), json(categories.mapValues { Array($0.prefix(3)) }))
    }
    func add(_ notification: NotificationRecord) -> Bool { send(Int(SF_NOTIFY_ADD), json(notification)) != nil }
    func pending() -> [NotificationRecord] { list(Int(SF_NOTIFY_PENDING)) }
    func removePending(_ ids: [String]?) { send(Int(SF_NOTIFY_REMOVE), ids.flatMap { json($0) }) }
    func removeDelivered() { send(Int(SF_NOTIFY_CLEAR)) }

    func listen(_ changed: @escaping @Sendable () -> Void) {
        lock.withLock { self.changed = changed }
        send(Int(SF_NOTIFY_LISTEN))
    }

    func takeArrivals() -> [NotificationRecord] { list(Int(SF_NOTIFY_ARRIVALS)) }
    func show(_ arrival: NotificationRecord) { send(Int(SF_NOTIFY_SHOW), json(arrival)) }
    func takeAnswers() -> [NotificationAnswer] { list(Int(SF_NOTIFY_ANSWERS)) }
}
