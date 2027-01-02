import Foundation
import Testing
@testable import FieldNotesCore

@Suite struct StatisticsTests {
    private let now = day(2026, 5, 20, 15)

    private func entry(_ date: Date, _ activity: Activity = .hike, km: Double = 10, climb: Double = 100, minutes: Double = 60, rating: Int = 0) -> Entry {
        Entry(title: "x", activity: activity, startedAt: date, duration: minutes * 60, distance: km * 1000, elevationGain: climb, rating: rating)
    }

    @Test func rangesCoverWholeDays() {
        #expect(InsightsRange.month.interval(now: now, calendar: utc) == DateInterval(start: day(2026, 4, 21, 0), end: day(2026, 5, 21, 0)))
        #expect(InsightsRange.month.previousInterval(now: now, calendar: utc) == DateInterval(start: day(2026, 3, 22, 0), end: day(2026, 4, 21, 0)))
        #expect(InsightsRange.all.interval(now: now, calendar: utc) == nil)
        #expect(InsightsRange.all.previousInterval(now: now, calendar: utc) == nil)
        let backwards = InsightsRange.custom(from: day(2026, 5, 9), through: day(2026, 5, 7))
        #expect(backwards.interval(now: now, calendar: utc) == DateInterval(start: day(2026, 5, 7, 0), end: day(2026, 5, 10, 0)))
    }

    @Test func theDatabaseCountsWhatTheRangeCovers() async throws {
        let journal = try await JournalRepository.open(at: nil)
        for (date, km) in [(day(2026, 4, 20, 23, 55), 1.0), (day(2026, 4, 21, 0), 2), (day(2026, 5, 20, 14), 4), (day(2025, 1, 1), 8)] {
            try await journal.save(draft("x", at: date) { $0.distance = km * 1000 }, now: now)
        }
        let archived = try #require(await journal.rows(matching: JournalFilter()).first)
        try await journal.setArchived(true, entry: archived.id)
        let month = try await journal.statistics(for: .month, now: now, calendar: utc)
        #expect(month.totals.outings == 2)
        #expect(month.totals.distance == 6000)
        #expect(month.previous?.distance == 1000)
        #expect(Totals.change(from: 1000, to: 6000) == 5)
        #expect(Totals.change(from: 0, to: 6000) == nil)
        let all = try await journal.statistics(for: .all, now: now, calendar: utc)
        #expect(all.totals.distance == 15_000)
        #expect(all.previous == nil)
        #expect(all.step == .month)
        #expect(all.series.count == 17)
        #expect(all.series.reduce(0) { $0 + $1.totals.distance } == 15_000)
    }

    @Test func theSeriesHasEveryWeekEvenQuietOnes() {
        let interval = InsightsRange.month.interval(now: now, calendar: utc)
        let statistics = Statistics(
            entries: [entry(day(2026, 5, 18), km: 5), entry(day(2026, 5, 19), km: 7), entry(day(2026, 4, 28), km: 3)],
            previous: nil, interval: interval, now: now, calendar: utc)
        #expect(statistics.step == .week)
        // Weeks start on Monday here.
        #expect(statistics.series.map(\.start) == [20, 27].map { day(2026, 4, $0, 0) } + [4, 11, 18].map { day(2026, 5, $0, 0) })
        #expect(statistics.series.map(\.totals.distance) == [0, 3000, 0, 0, 12_000])
        #expect(statistics.series.map(\.totals.outings) == [0, 1, 0, 0, 2])
    }

    /// Seven days are not always 168 hours.
    @Test func theSeriesCrossesAClockChange() {
        var denver = utc
        denver.timeZone = TimeZone(identifier: "America/Denver")!
        let end = denver.date(from: DateComponents(year: 2026, month: 3, day: 12, hour: 9))!
        let range = InsightsRange.custom(from: denver.date(byAdding: .day, value: -9, to: end)!, through: end)
        let ride = entry(denver.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 0, minute: 30))!)
        let statistics = Statistics(entries: [ride], previous: nil, interval: range.interval(now: end, calendar: denver), now: end, calendar: denver)
        #expect(statistics.step == .day)
        #expect(statistics.series.count == 10)
        #expect(statistics.series.allSatisfy { denver.component(.hour, from: $0.start) == 0 })
        // The steps touch, also across the clock change, and a chart draws each one inside itself.
        #expect(zip(statistics.series, statistics.series.dropFirst()).allSatisfy { $0.end == $1.start })
        #expect(statistics.series.allSatisfy { $0.start < $0.middle && $0.middle < $0.end })
        #expect(statistics.series[8].totals.outings == 1)
    }

    @Test func sharesAndRecords() throws {
        let long = entry(day(2026, 5, 1), .ride, km: 80, climb: 300, minutes: 200, rating: 4)
        let high = entry(day(2026, 5, 2), .hike, km: 12, climb: 1400, minutes: 400, rating: 5)
        let tie = entry(day(2026, 5, 3), .hike, km: 3, climb: 20, minutes: 30, rating: 5)
        let statistics = Statistics(entries: [long, high, tie], previous: [], interval: nil, now: now, calendar: utc)
        #expect(statistics.shares.map(\.activity) == [.hike, .ride])
        #expect(abs(statistics.shares[0].fraction - 2.0 / 3) < 1e-9)
        #expect(abs(statistics.shares.reduce(0) { $0 + $1.fraction } - 1) < 1e-9)
        #expect(statistics.records.longest == long)
        #expect(statistics.records.highest == high)
        #expect(statistics.records.bestRated == tie)
        #expect(try #require(statistics.averageRating) == 14.0 / 3)
        #expect(statistics.previous == Totals())
    }

    @Test func anEmptyJournalHasNoRecordsAndNoCrash() {
        let statistics = Statistics(entries: [], previous: nil, interval: nil, now: now, calendar: utc)
        #expect(statistics.totals == Totals())
        #expect(statistics.shares.isEmpty)
        #expect(statistics.records.longest == nil)
        #expect(statistics.averageRating == nil)
        #expect(statistics.weekStreak == 0)
        #expect(statistics.series.count == 1)
    }

    @Test func theStreakSurvivesUntilTheWeekIsOver() {
        func streak(_ days: [Date]) -> Int { Statistics.weekStreak(days, now: now, calendar: utc) }
        #expect(streak([day(2026, 5, 18), day(2026, 5, 11), day(2026, 5, 8)]) == 3)
        #expect(streak([day(2026, 5, 13), day(2026, 5, 5)]) == 2)
        #expect(streak([day(2026, 5, 5)]) == 0)
        #expect(streak([day(2026, 5, 19), day(2026, 5, 18), day(2026, 5, 4)]) == 1)
    }
}
