import Foundation
import LocalData

/// The period that Insights looks at. The last day is part of it.
public enum InsightsRange: Hashable, Sendable {
    case month, quarter, year, all
    case custom(from: Date, through: Date)

    /// From midnight to midnight, so that a whole day counts. Nil means no limit.
    public func interval(now: Date, calendar: Calendar) -> DateInterval? {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        func last(_ days: Int) -> DateInterval {
            DateInterval(start: calendar.date(byAdding: .day, value: -days, to: tomorrow) ?? now, end: tomorrow)
        }
        switch self {
        case .month: return last(30)
        case .quarter: return last(91)
        case .year: return last(365)
        case .all: return nil
        case .custom(let from, let through):
            // The user can pick the two dates in either order.
            let first = calendar.startOfDay(for: min(from, through))
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(from, through))) ?? max(from, through)
            return DateInterval(start: first, end: end)
        }
    }

    /// The period of the same length just before, for "more than last time".
    public func previousInterval(now: Date, calendar: Calendar) -> DateInterval? {
        guard let current = interval(now: now, calendar: calendar) else { return nil }
        let days = calendar.dateComponents([.day], from: current.start, to: current.end).day ?? 0
        guard let start = calendar.date(byAdding: .day, value: -days, to: current.start) else { return nil }
        return DateInterval(start: start, end: current.start)
    }
}

public struct Totals: Equatable, Sendable {
    public var outings = 0
    public var distance = 0.0
    public var elevationGain = 0.0
    public var duration = 0.0

    public init() {}

    init(_ entries: some Sequence<Entry>) {
        for entry in entries { add(entry) }
    }

    mutating func add(_ entry: Entry) {
        outings += 1
        distance += entry.distance
        elevationGain += entry.elevationGain
        duration += entry.duration
    }

    /// The change against an earlier value as a fraction, or nil when there was nothing to compare with.
    public static func change(from old: Double, to new: Double) -> Double? {
        old > 0 ? (new - old) / old : nil
    }
}

/// One step of the time axis. Quiet weeks are in the series too, with zeros: a gap is information.
public struct ChartPoint: Identifiable, Equatable, Sendable {
    public let start: Date
    /// The start of the next step.
    public let end: Date
    public var totals: Totals
    public var id: Date { start }
    /// Where a chart draws the step: a bar stands in the middle of its week, not on the line before it.
    public var middle: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

    public init(start: Date, end: Date, totals: Totals) {
        self.start = start
        self.end = end
        self.totals = totals
    }
}

public struct ActivityShare: Identifiable, Equatable, Sendable {
    public let activity: Activity
    public let totals: Totals
    /// Of all outings, 0 to 1.
    public let fraction: Double
    public var id: Activity { activity }
}

public struct Records: Equatable, Sendable {
    public let longest: Entry?
    public let highest: Entry?
    public let bestRated: Entry?

    init(_ entries: [Entry]) {
        // Ties go to the newer entry, which the reader remembers.
        func best(_ measure: (Entry) -> Double) -> Entry? {
            entries.filter { measure($0) > 0 }.max { (measure($0), $0.startedAt) < (measure($1), $1.startedAt) }
        }
        longest = best(\.distance)
        highest = best(\.elevationGain)
        bestRated = best { Double($0.rating) }
    }
}

public struct Statistics: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case day, week, month

        var component: Calendar.Component {
            switch self {
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            }
        }

        /// Between about 8 and 20 bars read well on a phone.
        static func fitting(_ interval: DateInterval) -> Step {
            let days = interval.duration / 86_400
            return days <= 16 ? .day : days <= 140 ? .week : .month
        }
    }

    public let totals: Totals
    public let previous: Totals?
    public let step: Step
    public let series: [ChartPoint]
    public let shares: [ActivityShare]
    public let records: Records
    /// Weeks in a row with an outing, counted back from this week.
    public let weekStreak: Int
    public let averageRating: Double?

    /// `entries` can be in any order. `previous` holds the entries of the period before.
    public init(entries: [Entry], previous: [Entry]?, interval: DateInterval?, now: Date, calendar: Calendar) {
        totals = Totals(entries)
        self.previous = previous.map { Totals($0) }
        let covered = interval ?? Self.span(of: entries, now: now, calendar: calendar)
        step = Step.fitting(covered)
        series = Self.series(of: entries, in: covered, step: step, calendar: calendar)
        let count = entries.count
        shares = Dictionary(grouping: entries, by: \.activity)
            .map { ActivityShare(activity: $0.key, totals: Totals($0.value), fraction: Double($0.value.count) / Double(count)) }
            .sorted { ($0.totals.outings, $0.totals.duration, $1.activity.rawValue) > ($1.totals.outings, $1.totals.duration, $0.activity.rawValue) }
        records = Records(entries)
        weekStreak = Self.weekStreak(entries.map(\.startedAt), now: now, calendar: calendar)
        let ratings = entries.map(\.rating).filter { $0 > 0 }
        averageRating = ratings.isEmpty ? nil : Double(ratings.reduce(0, +)) / Double(ratings.count)
    }

    private static func span(of entries: [Entry], now: Date, calendar: Calendar) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        let first = entries.map(\.startedAt).min().map { min(calendar.startOfDay(for: $0), today) } ?? today
        return DateInterval(start: first, end: calendar.date(byAdding: .day, value: 1, to: today) ?? now)
    }

    private static func series(of entries: [Entry], in interval: DateInterval, step: Step, calendar: Calendar) -> [ChartPoint] {
        func start(_ date: Date) -> Date { calendar.dateInterval(of: step.component, for: date)?.start ?? date }
        var byStart: [Date: Totals] = [:]
        for entry in entries { byStart[start(entry.startedAt), default: Totals()].add(entry) }
        var points: [ChartPoint] = []
        var next = start(interval.start)
        while next < interval.end {
            // The calendar adds the step: weeks with a clock change are not seven times 86,400 seconds.
            guard let following = calendar.date(byAdding: step.component, value: 1, to: next), following > next else { break }
            points.append(ChartPoint(start: next, end: following, totals: byStart[next] ?? Totals()))
            next = following
        }
        return points
    }

    static func weekStreak(_ dates: [Date], now: Date, calendar: Calendar) -> Int {
        func week(_ date: Date) -> Date? { calendar.dateInterval(of: .weekOfYear, for: date)?.start }
        let active = Set(dates.compactMap(week))
        guard var current = week(now) else { return 0 }
        // The streak lives until this week is over.
        if !active.contains(current) {
            guard let last = calendar.date(byAdding: .weekOfYear, value: -1, to: current) else { return 0 }
            current = last
        }
        var count = 0
        while active.contains(current) {
            count += 1
            guard let last = calendar.date(byAdding: .weekOfYear, value: -1, to: current) else { break }
            current = last
        }
        return count
    }
}
