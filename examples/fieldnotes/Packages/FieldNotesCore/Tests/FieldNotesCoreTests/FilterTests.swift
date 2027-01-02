import Foundation
import Testing
@testable import FieldNotesCore

@Suite struct FilterTests {
    private func journal() async throws -> (JournalRepository, lake: FieldNotesCore.Tag, friends: FieldNotesCore.Tag) {
        let journal = try await JournalRepository.open(at: nil)
        let lake = try await journal.addTag(named: "Lake"), friends = try await journal.addTag(named: "With friends")
        func add(_ title: String, _ date: Date, _ activity: Activity, rating: Int, distance: Double, climb: Double,
                 tags: Set<UUID> = [], place: String = "", notes: String = "", photo: Bool = false) async throws {
            try await journal.save(draft(title, at: date) {
                $0.activity = activity
                $0.rating = rating
                $0.distance = distance
                $0.elevationGain = climb
                $0.tagIDs = tags
                $0.place = place
                $0.notes = notes
                if photo { $0.photo = .replace(Data([1])) }
            }, now: day(2026, 12, 1))
        }
        try await add("Café ridge", day(2026, 5, 3), .hike, rating: 5, distance: 12_000, climb: 900, tags: [friends.id], place: "Nötch", photo: true)
        try await add("Canal", day(2026, 5, 20), .run, rating: 3, distance: 21_000, climb: 10, notes: "100% flat_path")
        try await add("Heron Island", day(2026, 4, 9), .paddle, rating: 4, distance: 9_000, climb: 0, tags: [lake.id, friends.id])
        try await add("松林 loop", day(2026, 6, 1), .hike, rating: 0, distance: 4_000, climb: 120, tags: [lake.id])
        return (journal, lake, friends)
    }

    private func titles(_ journal: JournalRepository, _ change: (inout JournalFilter) -> Void) async throws -> [String] {
        var filter = JournalFilter()
        change(&filter)
        return try await journal.rows(matching: filter).map(\.entry.title)
    }

    @Test func searchFoldsCaseAccentsAndWidthAndNeedsEveryWord() async throws {
        let (journal, _, _) = try await journal()
        #expect(try await titles(journal) { $0.search = "CAFE" } == ["Café ridge"])
        #expect(try await titles(journal) { $0.search = "notch ridge" } == ["Café ridge"])
        #expect(try await titles(journal) { $0.search = "ｃａｎａｌ" } == ["Canal"])
        #expect(try await titles(journal) { $0.search = "松林" } == ["松林 loop"])
        #expect(try await titles(journal) { $0.search = "ridge canal" }.isEmpty)
        #expect(try await titles(journal) { $0.search = "   " }.count == 4)
    }

    @Test func searchFindsTagsTogetherWithText() async throws {
        let (journal, _, _) = try await journal()
        #expect(try await titles(journal) { $0.search = "friends" } == ["Café ridge", "Heron Island"])
        #expect(try await titles(journal) { $0.search = "friends heron" } == ["Heron Island"])
    }

    /// `%` and `_` are wildcards in SQL and quotes end a string. Here they are letters.
    @Test func searchTreatsSQLCharactersAsText() async throws {
        let (journal, _, _) = try await journal()
        #expect(try await titles(journal) { $0.search = "%" } == ["Canal"])
        #expect(try await titles(journal) { $0.search = "flat_path" } == ["Canal"])
        #expect(try await titles(journal) { $0.search = "flatXpath" }.isEmpty)
        #expect(try await titles(journal) { $0.search = "'\" OR 1=1 --" }.isEmpty)
    }

    @Test func filtersCombine() async throws {
        let (journal, lake, friends) = try await journal()
        #expect(try await titles(journal) { $0.activities = [.hike] } == ["松林 loop", "Café ridge"])
        #expect(try await titles(journal) { $0.activities = [.hike, .run] }.count == 3)
        #expect(try await titles(journal) { $0.tagIDs = [lake.id] } == ["松林 loop", "Heron Island"])
        #expect(try await titles(journal) { $0.tagIDs = [lake.id, friends.id] }.count == 3)
        #expect(try await titles(journal) { $0.minimumRating = 4 } == ["Café ridge", "Heron Island"])
        #expect(try await titles(journal) { $0.onlyWithPhoto = true } == ["Café ridge"])
        #expect(try await titles(journal) { $0.activities = [.hike]; $0.tagIDs = [lake.id]; $0.search = "loop" } == ["松林 loop"])
        #expect(try await titles(journal) { $0.activities = [.hike]; $0.minimumRating = 5; $0.search = "heron" }.isEmpty)
    }

    @Test func ordersPutPinnedFirst() async throws {
        let (journal, _, _) = try await journal()
        #expect(try await titles(journal) { $0.order = .newest } == ["松林 loop", "Canal", "Café ridge", "Heron Island"])
        #expect(try await titles(journal) { $0.order = .oldest } == ["Heron Island", "Café ridge", "Canal", "松林 loop"])
        #expect(try await titles(journal) { $0.order = .longest } == ["Canal", "Café ridge", "Heron Island", "松林 loop"])
        #expect(try await titles(journal) { $0.order = .highest }.first == "Café ridge")
        #expect(try await titles(journal) { $0.order = .bestRated } == ["Café ridge", "Heron Island", "Canal", "松林 loop"])
        let heron = try #require(await journal.rows(matching: JournalFilter()).first { $0.entry.title == "Heron Island" })
        try await journal.setPinned(true, entry: heron.id)
        #expect(try await titles(journal) { $0.order = .newest }.first == "Heron Island")
    }

    @Test func theArchiveIsASeparateList() async throws {
        let (journal, _, _) = try await journal()
        let canal = try #require(await journal.rows(matching: JournalFilter()).first { $0.entry.title == "Canal" })
        try await journal.setArchived(true, entry: canal.id)
        #expect(try await titles(journal) { _ in }.count == 3)
        #expect(try await titles(journal) { $0.showsArchive = true } == ["Canal"])
    }

    @Test func clearKeepsTheListAndItsOrder() {
        var filter = JournalFilter()
        filter.search = "a"
        filter.toggle(.hike)
        filter.toggle(.run)
        filter.toggle(.run)
        filter.toggle(tag: UUID())
        filter.minimumRating = 3
        filter.onlyWithPhoto = true
        filter.showsArchive = true
        filter.order = .longest
        #expect(filter.activities == [.hike])
        #expect(filter.activeCount == 4)
        filter.clear()
        #expect(!filter.isNarrowing)
        #expect(filter.showsArchive && filter.order == .longest)
    }

    @Test func sectionsAreMonthsWithPinnedOnTop() async throws {
        let (journal, _, _) = try await journal()
        let heron = try #require(await journal.rows(matching: JournalFilter()).first { $0.entry.title == "Heron Island" })
        try await journal.setPinned(true, entry: heron.id)
        let rows = try await journal.rows(matching: JournalFilter())
        let sections = JournalSection.sections(of: rows, order: .newest, calendar: utc)
        #expect(sections.map(\.kind) == [.pinned, .month(day(2026, 6, 1, 0)), .month(day(2026, 5, 1, 0))])
        #expect(sections.map(\.rows.count) == [1, 1, 2])
        #expect(sections[2].distance == 33_000)
        #expect(JournalSection.sections(of: rows, order: .longest, calendar: utc).map(\.kind) == [.pinned, .ranked])
        #expect(JournalSection.sections(of: [], order: .longest, calendar: utc).isEmpty)
    }

    /// An outing late in the evening belongs to the month of the place where the reader is.
    @Test func monthsFollowTheTimeZone() {
        let late = JournalRow(entry: Entry(title: "Late", startedAt: day(2026, 5, 31, 23)), hasPhoto: false)
        var tokyo = utc
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let section = JournalSection.sections(of: [late], order: .newest, calendar: tokyo)[0]
        #expect(section.kind == .month(tokyo.date(from: DateComponents(year: 2026, month: 6, day: 1))!))
    }
}
