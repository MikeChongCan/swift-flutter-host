import Foundation
import LocalData
import Testing
@testable import FieldNotesCore

@Suite struct RepositoryTests {
    @Test func everythingSurvivesClosingAndReopeningTheFile() async throws {
        try await withFolder { folder in
            let url = folder.appendingPathComponent("a folder/journal.sqlite")
            let photo = Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0) })
            var first = try await JournalRepository.open(at: url)
            let tag = try await first.addTag(named: "Summit")
            let saved = try await first.save(draft("Anvil Peak") {
                $0.place = "North side"
                $0.notes = "Line one\nLine two"
                $0.activity = .ski
                $0.weather = .snow
                $0.duration = 5400
                $0.distance = 12_345.6
                $0.elevationGain = 987
                $0.temperature = -4.5
                $0.rating = 5
                $0.tagIDs = [tag.id]
                $0.photo = .replace(photo)
            }, now: day(2026, 5, 2))
            try await first.setPinned(true, entry: saved.id)
            try await first.save(Preferences(appearance: .dark, units: .imperial, reminder: ReminderSchedule(isEnabled: true, weekday: 4, hour: 7, minute: 30)))
            await first.database.close()

            first = try await JournalRepository.open(at: url)
            let entry = try #require(await first.entry(saved.id))
            var expected = saved
            expected.isPinned = true
            #expect(entry == expected)
            #expect(entry.temperature == -4.5)
            #expect(try await first.photo(of: saved.id) == photo)
            #expect(try await first.tagIDs(of: saved.id) == [tag.id])
            #expect(try await first.tags() == [tag])
            let preferences = try #require(await first.preferences())
            #expect(preferences.appearance == .dark)
            #expect(preferences.units == .imperial)
            #expect(preferences.reminder == ReminderSchedule(isEnabled: true, weekday: 4, hour: 7, minute: 30))
            await first.database.close()
        }
    }

    @Test func savingTheSameDraftTwiceMakesOneEntry() async throws {
        let journal = try await JournalRepository.open(at: nil)
        var new = draft("Once")
        try await journal.save(new, now: day(2026, 5, 1))
        new.title = "Once, better"
        try await journal.save(new, now: day(2026, 5, 1, 13))
        let rows = try await journal.rows(matching: JournalFilter())
        #expect(rows.map(\.entry.title) == ["Once, better"])
    }

    @Test func anEditKeepsTheCreationDateAndWhatTheListChangedMeanwhile() async throws {
        let journal = try await JournalRepository.open(at: nil)
        let entry = try await journal.save(draft("Old"), now: day(2026, 5, 1))
        var edit = EntryDraft(editing: entry, tagIDs: [])
        edit.title = "New"
        try await journal.setPinned(true, entry: entry.id)
        let edited = try await journal.save(edit, now: day(2026, 5, 9))
        #expect(edited.createdAt == entry.createdAt)
        #expect(edited.updatedAt == day(2026, 5, 9))
        #expect(edited.isPinned)
        #expect(try await journal.entry(entry.id) == edited)
    }

    @Test func anInvalidDraftNeverReachesTheDatabase() async throws {
        let journal = try await JournalRepository.open(at: nil)
        await #expect(throws: JournalError.invalidDraft([.missingTitle])) {
            try await journal.save(draft(" \n "), now: day(2026, 5, 1))
        }
        await #expect(throws: JournalError.invalidDraft([.startsInFuture])) {
            try await journal.save(draft("Tomorrow", at: day(2026, 5, 2)), now: day(2026, 5, 1))
        }
        await #expect(throws: JournalError.invalidDraft([.photoTooLarge])) {
            try await journal.save(draft("Huge") { $0.photo = .replace(Data(count: EntryPhoto.maximumBytes + 1)) }, now: day(2026, 5, 1))
        }
        #expect(try await journal.rows(matching: JournalFilter()).isEmpty)
    }

    @Test func aPhotoCanBeKeptReplacedAndRemoved() async throws {
        let journal = try await JournalRepository.open(at: nil)
        let entry = try await journal.save(draft("Photo") { $0.photo = .replace(Data([1])) }, now: day(2026, 5, 1))
        var edit = EntryDraft(editing: entry, tagIDs: [])
        try await journal.save(edit, now: day(2026, 5, 1))
        #expect(try await journal.photo(of: entry.id) == Data([1]))
        edit.photo = .replace(Data([2, 3]))
        try await journal.save(edit, now: day(2026, 5, 1))
        #expect(try await journal.photo(of: entry.id) == Data([2, 3]))
        #expect(try await journal.rows(matching: JournalFilter()).first?.hasPhoto == true)
        edit.photo = .remove
        try await journal.save(edit, now: day(2026, 5, 1))
        #expect(try await journal.photo(of: entry.id) == nil)
        #expect(try await journal.rows(matching: JournalFilter()).first?.hasPhoto == false)
    }

    @Test func undoBringsBackTheEntryWithPhotoAndTags() async throws {
        let journal = try await JournalRepository.open(at: nil)
        let kept = try await journal.addTag(named: "Kept"), gone = try await journal.addTag(named: "Gone")
        let entry = try await journal.save(draft("Back") {
            $0.tagIDs = [kept.id, gone.id]
            $0.photo = .replace(Data([9]))
        }, now: day(2026, 5, 1))
        let deleted = try await journal.delete(entry: entry.id)
        #expect(try await journal.entry(entry.id) == nil)
        // The rows that belong to the entry went with it.
        #expect(try await journal.database.count(EntryTag.self) == 0)
        #expect(try await journal.database.count(EntryPhoto.self) == 0)
        try await journal.delete(gone)
        try await journal.restore(deleted)
        #expect(try await journal.entry(entry.id) == entry)
        #expect(try await journal.photo(of: entry.id) == Data([9]))
        #expect(try await journal.tagIDs(of: entry.id) == [kept.id])
        await #expect(throws: JournalError.entryNotFound) { try await journal.delete(entry: UUID()) }
    }

    @Test func archivingTakesThePinAway() async throws {
        let journal = try await JournalRepository.open(at: nil)
        let entry = try await journal.save(draft("Pinned"), now: day(2026, 5, 1))
        try await journal.setPinned(true, entry: entry.id)
        try await journal.setArchived(true, entry: entry.id)
        var stored = try #require(await journal.entry(entry.id))
        #expect(stored.isArchived && !stored.isPinned)
        try await journal.setPinned(true, entry: entry.id)
        try await journal.setArchived(false, entry: entry.id)
        stored = try #require(await journal.entry(entry.id))
        #expect(!stored.isArchived && stored.isPinned)
    }

    @Test func tagNamesAreUniqueWithoutCaseAndAccents() async throws {
        let journal = try await JournalRepository.open(at: nil)
        let cafe = try await journal.addTag(named: "  Café ")
        #expect(cafe.name == "Café")
        await #expect(throws: JournalError.duplicateTag("CAFE")) { try await journal.addTag(named: "CAFE") }
        await #expect(throws: JournalError.emptyTagName) { try await journal.addTag(named: "  ") }
        var other = try await journal.addTag(named: "River")
        #expect(other.color != cafe.color)
        other.name = "cafe"
        await #expect(throws: JournalError.duplicateTag("cafe")) { try await journal.update(other) }
        other.name = "Creek"
        try await journal.update(other)
        // A tag may change the case of its own name.
        var renamed = cafe
        renamed.name = "CAFÉ"
        try await journal.update(renamed)
        #expect(try await journal.tags().map(\.name) == ["CAFÉ", "Creek"])
    }

    @Test func aTagDeletedWhileTheEditorIsOpenIsLeftOut() async throws {
        let journal = try await JournalRepository.open(at: nil)
        let tag = try await journal.addTag(named: "Short life")
        try await journal.delete(tag)
        let entry = try await journal.save(draft("Fine") { $0.tagIDs = [tag.id] }, now: day(2026, 5, 1))
        #expect(try await journal.tagIDs(of: entry.id).isEmpty)
    }
}
