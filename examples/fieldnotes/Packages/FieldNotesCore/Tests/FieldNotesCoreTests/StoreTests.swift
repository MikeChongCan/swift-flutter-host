import Foundation
import Testing
@testable import FieldNotesCore

@MainActor @Suite struct StoreTests {
    private func demo() async throws -> FieldNotesStore {
        let store = try await FieldNotesStore.open(at: nil, reminders: InMemoryReminders(), isDemo: true, now: { DemoSeed.date }, calendar: { utc })
        try await eventually { store.isLoaded && !store.tags.isEmpty && !store.tagIDsByEntry.isEmpty }
        return store
    }

    private func empty(reminders: InMemoryReminders = InMemoryReminders()) async throws -> FieldNotesStore {
        let store = try await FieldNotesStore.open(at: nil, reminders: reminders, locale: Locale(identifier: "zh_CN"), now: { day(2026, 5, 1) }, calendar: { utc })
        try await eventually { store.isLoaded }
        return store
    }

    @Test func theDemoIsTheSameEveryTime() async throws {
        #expect(DemoSeed.contents(calendar: utc) == DemoSeed.contents(calendar: utc))
        let contents = DemoSeed.contents(calendar: utc)
        #expect(Set(contents.entries.map(\.entry.id)).count == contents.entries.count)
        #expect(contents.entries.allSatisfy { $0.entry.startedAt <= DemoSeed.date })
        #expect(Set(contents.entries.map(\.entry.activity)) == Set(Activity.allCases))
        #expect(contents.entries.allSatisfy { EntryDraft(editing: $0.entry, tagIDs: []).problems(now: DemoSeed.date).isEmpty })
        let store = try await demo()
        #expect(store.rows.count == contents.entries.count - 1)
        #expect(store.sections.first?.kind == .pinned)
        #expect(store.rows.first?.entry.title == "Cranes at the marsh")
        #expect(store.tags(of: store.rows[0].id).map(\.name) == ["Solo", "Sunrise"])
        #expect(try await store.repository.contents().entries.count == contents.entries.count)
    }

    @Test func aChangeReachesTheListByItself() async throws {
        let store = try await empty()
        let revision = store.revision
        #expect(store.units == .metric)
        #expect(await store.save(store.newDraft(title: "Hello")))
        try await eventually { store.rows.count == 1 }
        #expect(store.revision > revision)
        let entry = store.rows[0].entry
        await store.togglePin(entry)
        try await eventually { store.sections.first?.kind == .pinned }
        await store.toggleArchive(store.rows[0].entry)
        try await eventually { store.rows.isEmpty }
        store.filter.showsArchive = true
        try await eventually { store.rows.map(\.entry.title) == ["Hello"] }
        #expect(store.problem == nil)
    }

    /// The demo's first row is a pinned outing that is older than the newest one.
    @Test func aNewEntryStartsWithTheNewestActivity() async throws {
        let store = try await demo()
        #expect(store.rows.first?.entry.activity == .wildlife)
        #expect(store.newDraft().activity == .hike)
        #expect(store.newDraft(activity: .ski).activity == .ski)
        store.filter.order = .oldest
        try await eventually { store.rows.last?.entry.title == "First snow on Larch Ridge" }
        #expect(store.newDraft().activity == .hike)
        #expect(try await empty().newDraft().activity == .hike)
    }

    @Test func theFilterRestartsTheQuery() async throws {
        let store = try await demo()
        store.filter.search = "larch"
        try await eventually { store.rows.map(\.entry.title) == ["First snow on Larch Ridge"] }
        store.filter.search = ""
        store.filter.activities = [.ski]
        try await eventually { store.rows.count == 2 }
        await store.refresh()
        #expect(store.rows.count == 2)
    }

    @Test func editingReadsLinksEvenWhenTheListHasNone() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            let store = try await FieldNotesStore.open(at: url, reminders: InMemoryReminders())
            let tag = try await store.repository.addTag(named: "Ridge")
            var first = store.newDraft(title: "First")
            first.tagIDs = [tag.id]
            #expect(await store.save(first))
            try await eventually { store.tagIDsByEntry[first.entryID] == [tag.id] }

            // A second connection changes the file without updating this store's observed links.
            let writer = try await JournalRepository.open(at: url)
            var second = store.newDraft(title: "Second")
            second.tagIDs = [tag.id]
            let entry = try await writer.save(second, now: store.now)
            await writer.database.close()
            #expect(store.tagIDsByEntry[entry.id] == nil)
            let navigator = Navigator()
            await navigator.edit(entry, in: store)
            var edited = try #require(navigator.draft)
            #expect(edited.tagIDs == [tag.id])
            edited.title = "Updated"
            #expect(await store.save(edited))
            #expect(try await store.repository.tagIDs(of: entry.id) == [tag.id])
            await store.repository.database.close()
        }
    }

    @Test func aFailedTagReadDoesNotOpenTheEditor() async throws {
        let store = try await demo()
        let entry = store.rows[0].entry
        await store.repository.database.close()
        let navigator = Navigator()
        await navigator.edit(entry, in: store)
        #expect(navigator.draft == nil)
        guard case .system(let message) = store.problem else {
            Issue.record("Missing tag read error")
            return
        }
        #expect(message.contains("closed"))
    }

    @Test func deleteAndUndo() async throws {
        let store = try await demo()
        let entry = store.rows[2].entry, count = store.rows.count
        await store.delete(entry)
        try await eventually { store.rows.count == count - 1 }
        #expect(store.deleted?.entry == entry)
        await store.undoDelete()
        try await eventually { store.rows.count == count }
        #expect(store.deleted == nil)
        #expect(store.rows[2].entry == entry)
        #expect(!store.tags(of: entry.id).isEmpty)
    }

    @Test func aFailureIsShownAndTheEditorStaysOpen() async throws {
        let store = try await empty()
        #expect(await store.save(store.newDraft()) == false)
        #expect(store.problem == .journal(.invalidDraft([.missingTitle])))
        store.problem = nil
        #expect(await store.addTag(named: "One") != nil)
        #expect(await store.addTag(named: "one") == nil)
        #expect(store.problem == .journal(.duplicateTag("one")))
        store.problem = nil
        await store.repository.database.close()
        await store.refresh()
        guard case .system(let words) = store.problem else { return #expect(Bool(false), "A closed database must be a problem") }
        #expect(words.contains("closed"))
    }

    @Test func deletingATagClearsItFromTheFilter() async throws {
        let store = try await demo()
        let tag = store.tags[0], all = store.rows.count
        store.filter.tagIDs = [tag.id]
        try await eventually { store.rows.count < all }
        await store.delete(tag)
        try await eventually { store.rows.count == all && store.tags.count == 4 }
        #expect(store.filter.tagIDs.isEmpty)
    }

    @Test func preferencesSurviveARestart() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            var store = try await FieldNotesStore.open(at: url, reminders: InMemoryReminders())
            for appearance in [Appearance.light, .dark, .light, .dark] { store.preferences.appearance = appearance }
            store.preferences.units = .imperial
            await store.flushPreferences()
            await store.repository.database.close()
            store = try await FieldNotesStore.open(at: url, reminders: InMemoryReminders())
            #expect(store.preferences.appearance == .dark)
            #expect(store.preferences.units == .imperial)
            await store.repository.database.close()
        }
    }

    @Test func theReminderNeedsThePermission() async throws {
        let granted = InMemoryReminders()
        var store = try await empty(reminders: granted)
        await store.setReminder(ReminderSchedule(isEnabled: true, hour: 8)).value
        #expect(granted.pending?.hour == 8)
        #expect(store.preferences.reminder.isEnabled)
        #expect(store.reminderPermission == .granted)
        await store.setReminder(ReminderSchedule(isEnabled: false, hour: 8)).value
        #expect(granted.pending == nil)
        #expect(!store.preferences.reminder.isEnabled)

        let denied = InMemoryReminders(answer: .denied)
        store = try await empty(reminders: denied)
        await store.setReminder(ReminderSchedule(isEnabled: true)).value
        #expect(denied.pending == nil)
        #expect(!store.preferences.reminder.isEnabled)
        #expect(store.reminderPermission == .denied)
    }

    /// The first schedule reaches a slow system last if nothing keeps the order.
    @Test func theLastReminderWins() async throws {
        let slow = SlowReminders()
        let store = try await FieldNotesStore.open(at: nil, reminders: slow, now: { day(2026, 5, 1) }, calendar: { utc })
        store.setReminder(ReminderSchedule(isEnabled: true, hour: 6))
        store.setReminder(ReminderSchedule(isEnabled: true, hour: 7))
        await store.setReminder(ReminderSchedule(isEnabled: true, hour: 8)).value
        #expect(slow.hours == [6, 7, 8])
        #expect(store.preferences.reminder.hour == 8)
    }

    @Test func samplesReplaceTheJournalAndEraseEmptiesIt() async throws {
        let store = try await empty()
        #expect(await store.save(store.newDraft(title: "Mine")))
        store.filter.search = "nothing"
        await store.loadSamples()
        try await eventually { store.rows.count == DemoSeed.contents(calendar: utc).entries.count - 1 }
        #expect(store.filter == JournalFilter())
        #expect(store.rows.allSatisfy { $0.entry.startedAt <= day(2026, 5, 1, 23) })
        store.preferences.appearance = .dark
        await store.eraseJournal()
        try await eventually { store.rows.isEmpty && store.tags.isEmpty }
        #expect(store.preferences.appearance == .dark)
    }

    @Test func insightsAndExportComeFromTheSameJournal() async throws {
        let store = try await demo()
        let all = try #require(await store.statistics(for: .all))
        #expect(all.totals.outings == 22)
        #expect(all.records.highest?.title == "Glass Pass and back")
        #expect(all.records.longest?.title == "Spring century, half of it")
        #expect(all.weekStreak == 4)
        let exported = try #require(await store.export(.markdown, labels: ExportLabels(), locale: english))
        let markdown = exported.text
        #expect(exported.entryCount == 22)
        #expect(markdown.components(separatedBy: "\n## ").count == 23)
        #expect(markdown.contains("- **Tags**: Summit, With friends"))
    }

    @Test func linksWaitForTheEditor() async throws {
        let store = try await demo()
        let navigator = Navigator(), id = store.rows[0].id
        navigator.tab = .settings
        navigator.open(DeepLink.new(title: "From a link", activity: .ride).url, in: store)
        #expect(navigator.tab == .journal)
        #expect(navigator.draft?.title == "From a link")
        #expect(navigator.draft?.activity == .ride)
        navigator.open(DeepLink.entry(id).url, in: store)
        #expect(navigator.draft?.title == "From a link")
        #expect(navigator.path.isEmpty)
        navigator.draft = nil
        navigator.editorDidClose(in: store)
        #expect(navigator.path == [id])
        #expect(navigator.waitingLink == nil)
        navigator.open(URL(string: "fieldnotes://nowhere")!, in: store)
        #expect(navigator.rejectedLink?.host == "nowhere")
        navigator.leave(id)
        #expect(navigator.path.isEmpty)
    }

    @Test func aBrokenFileShowsAFailureAndCanBeTriedAgain() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            try Data("This is no database, and it is long enough to be read as one.".utf8).write(to: url)
            let launch = FieldNotesLaunch(demo: false, url: url) { InMemoryReminders() }
            await launch.open()
            guard case .failed = launch.phase else { return #expect(Bool(false), "The launch must fail") }
            // The app must not touch a file that it cannot read.
            #expect(try String(contentsOf: url, encoding: .utf8).hasPrefix("This is no database"))
            try FileManager.default.removeItem(at: url)
            await launch.open()
            guard case .ready(let store) = launch.phase else { return #expect(Bool(false), "The second try must work") }
            #expect(!store.isDemo)
            await store.repository.database.close()
        }
    }

    @Test func reattachingKeepsOneDatabaseAndResetsOnlyTheDemo() async throws {
        try await withFolder { folder in
            var persistent: FieldNotesLaunch?
            let url = folder.appendingPathComponent("journal.sqlite")
            @MainActor func attach(demo: Bool) -> FieldNotesLaunch {
                FieldNotesLaunch.forAttachment(demo: demo, persistent: &persistent) {
                    FieldNotesLaunch(demo: $0, url: url) { InMemoryReminders() }
                }
            }
            let first = attach(demo: false)
            await first.open()
            let demo = attach(demo: true)
            #expect(demo !== first)
            #expect(attach(demo: true) !== demo)
            let second = attach(demo: false)
            await second.open()
            guard case .ready(let original) = first.phase, case .ready(let reopened) = second.phase else {
                Issue.record("The journal must open on both attachments")
                return
            }
            #expect(!original.isDemo)
            #expect(original === reopened)
            await original.repository.database.close()
        }
    }

    @Test func demoModeTouchesNoFile() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("journal.sqlite")
            let launch = FieldNotesLaunch(demo: true, url: url) { fatalError("Demo mode must not reach the notification service") }
            await launch.open()
            guard case .ready(let store) = launch.phase else { return #expect(Bool(false), "The demo must open") }
            #expect(store.isDemo && store.now == DemoSeed.date)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }
}

@MainActor private final class SlowReminders: ReminderScheduling {
    private(set) var hours: [Int] = []

    func permission() async -> ReminderPermission { .granted }
    func requestPermission() async throws -> ReminderPermission { .granted }

    func apply(_ schedule: ReminderSchedule) async throws {
        // The first calls take the longest.
        try await Task.sleep(for: .milliseconds(hours.isEmpty ? 30 : 1))
        hours.append(schedule.hour)
    }
}
