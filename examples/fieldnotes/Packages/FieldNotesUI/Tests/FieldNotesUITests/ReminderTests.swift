import FieldNotesCore
import Foundation
import Testing
@testable import FieldNotesUI

@MainActor @Suite struct ReminderTests {
    @MainActor private final class Requests: ReminderScheduling {
        var added: [String] = []
        var removed: [String] = []
        var rejectAdd = false

        func permission() async -> ReminderPermission { .granted }
        func requestPermission() async throws -> ReminderPermission { .granted }

        func apply(_ schedule: ReminderSchedule) async throws {
            try await UserNotificationReminders.apply(schedule) { request in
                added.append(request.identifier)
                if rejectAdd { throw CocoaError(.fileWriteUnknown) }
            } remove: { identifiers in
                removed += identifiers
            }
        }
    }

    @Test func failedReplacementLeavesTheOldRequestAndTimeInPlace() async throws {
        let requests = Requests()
        let store = try await FieldNotesStore.open(at: nil, reminders: requests)
        let original = ReminderSchedule(isEnabled: true, hour: 8)
        await store.setReminder(original).value
        let id = try #require(requests.added.first)
        requests.rejectAdd = true
        await store.setReminder(ReminderSchedule(isEnabled: true, hour: 9)).value
        #expect(requests.added == [id, id])
        #expect(requests.removed.isEmpty)
        #expect(store.problem != nil)
        #expect(store.preferences.reminder == original)
        await store.flushPreferences()
        #expect(try await store.repository.preferences()?.reminder == original)

        await store.setReminder(ReminderSchedule(isEnabled: false)).value
        #expect(requests.removed == [id])
        #expect(requests.added.count == 2)
        #expect(!store.preferences.reminder.isEnabled)
    }
}
