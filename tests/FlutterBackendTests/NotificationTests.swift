import CHost
import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

/// What HostNotifications says to the system and reads from it. The Java side of it runs only on Android.
@Suite struct NotificationTests {
    private final class System: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [(Int, String?)] = [], _answers: [Int: String] = [:]
        var code = Int32(SF_SERVICE_DONE)
        var calls: [(Int, String?)] { lock.withLock { _calls } }
        private var _reports: [String] = []
        var reports: [String] { lock.withLock { _reports } }
        func report(_ name: String) { lock.withLock { _reports.append(name) } }
        func answer(_ operation: Int, _ text: String) { lock.withLock { _answers[operation] = text } }
        func call(_ operation: Int, _ text: String?) -> (code: Int32, answer: String) {
            lock.withLock {
                _calls.append((operation, text))
                return (code, _answers[operation] ?? "")
            }
        }
    }

    private let system = System()
    /// Reports go to the system here: the list of the process belongs to the tests that run at the same time.
    private var host: HostNotifications { HostNotifications(unsupported: { [system] in system.report($0) }) { [system] in system.call($0, $1) } }
    private let record = NotificationRecord(id: "a", title: "\u{E9}", body: "", hasSound: true, category: "c", at: 5, local: nil, extra: "{}")

    @Test func permission() {
        for (text, permission) in [("0", NotificationPermission.notDetermined), ("1", .denied), ("2", .authorized), ("", .denied)] {
            system.answer(Int(SF_NOTIFY_STATUS), text)
            #expect(host.permission == permission)
        }
    }

    @Test func aNotificationGoesAndComesBack() throws {
        #expect(host.add(record))
        let sent = try #require(system.calls.first)
        #expect(sent.0 == Int(SF_NOTIFY_ADD))
        // The names that Notifications.java reads.
        let json = try #require(try JSONSerialization.jsonObject(with: Data(sent.1!.utf8)) as? [String: Any])
        #expect(Set(json.keys) == ["id", "title", "body", "hasSound", "category", "at", "extra"])
        system.answer(Int(SF_NOTIFY_PENDING), "[\(sent.1!)]")
        #expect(host.pending() == [record])
        system.answer(Int(SF_NOTIFY_ANSWERS), "[{\"notification\":\(sent.1!),\"button\":\"b\"},{\"notification\":\(sent.1!)}]")
        #expect(host.takeAnswers() == [NotificationAnswer(notification: record, button: "b"), NotificationAnswer(notification: record, button: nil)])
        system.answer(Int(SF_NOTIFY_ARRIVALS), "broken")
        #expect(host.takeArrivals().isEmpty)
        host.removePending(["a"])
        host.removePending(nil)
        #expect(system.calls.suffix(2).map(\.1) == ["[\"a\"]", nil])
        system.code = Int32(SF_SERVICE_FAILED)
        #expect(!host.add(record))
    }

    @Test func oneQuestionForAllWhoAsk() async throws {
        let host = host
        // Register both callbacks before answering, even if the main queue runs immediately.
        let answers = AsyncStream<Bool>.makeStream()
        host.askForPermission { answers.continuation.yield($0) }
        host.askForPermission { answers.continuation.yield($0) }
        let deadline = ContinuousClock.now + .seconds(5)
        while system.calls.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(system.calls.map(\.0) == [Int(SF_NOTIFY_ASK)])
        host.handle(Int32(SF_NOTIFY_EVENT_ALLOWED))
        answers.continuation.finish()
        var received: [Bool] = []
        for await answer in answers.stream { received.append(answer) }
        #expect(received == [true, true])
        system.code = Int32(SF_SERVICE_MISSING)
        #expect(await withCheckedContinuation { waiting in host.askForPermission { waiting.resume(returning: $0) } } == false)
        #expect(system.reports == ["UNUserNotificationCenter"])
    }

    @Test func moreThanThreeButtonsAreReported() {
        let buttons = (0..<4).map { NotificationButton(id: "\($0)", title: "a") }
        host.setCategories(["a": Array(buttons.prefix(3))])
        #expect(system.reports.isEmpty)
        host.setCategories(["a": buttons])
        #expect(system.reports == ["UNNotificationCategory with more than 3 actions"])
        #expect(system.calls.map(\.0) == [Int(SF_NOTIFY_CATEGORIES), Int(SF_NOTIFY_CATEGORIES)])
    }

    @Test func anEventTellsTheListener() async {
        let host = host
        await confirmation { heard in
            host.listen { heard() }
            host.handle(Int32(SF_NOTIFY_EVENT_WAITING))
        }
        #expect(system.calls.map(\.0) == [Int(SF_NOTIFY_LISTEN)])
    }

    #if !os(Android)
    @Test func theRealOneSaysThatThisSystemHasNone() {
        #expect(sf_notify(Int32(SF_NOTIFY_STATUS), nil, 0, nil, nil) == SF_SERVICE_MISSING)
        let host = HostNotifications(unsupported: { [system] in system.report($0) }) { operation, _ in (sf_notify(Int32(operation), nil, 0, nil, nil), "") }
        #expect(host.permission == .denied && !host.add(record) && host.pending().isEmpty)
        #expect(Set(system.reports) == ["UNUserNotificationCenter"])
    }
    #endif
}
