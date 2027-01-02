import Foundation
import LocalData

/// Everything that narrows the journal. Empty sets and an empty search let all entries through.
public struct JournalFilter: Equatable, Sendable {
    public enum Order: String, CaseIterable, Identifiable, Sendable {
        case newest, oldest, longest, highest, bestRated
        public var id: String { rawValue }

        /// Months only make sense as sections while time is the order.
        public var isByDate: Bool { self == .newest || self == .oldest }

        /// Chosen by this code, never by the user's text, so it is safe as raw SQL.
        var clause: String {
            switch self {
            case .newest: "startedAt DESC, id"
            case .oldest: "startedAt ASC, id"
            case .longest: "distance DESC, startedAt DESC, id"
            case .highest: "elevationGain DESC, startedAt DESC, id"
            case .bestRated: "rating DESC, startedAt DESC, id"
            }
        }
    }

    public var search = ""
    public var activities: Set<Activity> = []
    /// An entry with any of these tags matches.
    public var tagIDs: Set<UUID> = []
    public var minimumRating = 0
    public var onlyWithPhoto = false
    public var showsArchive = false
    public var order = Order.newest

    public init() {}

    /// Filters that hide entries, without the search field and the order, which show themselves.
    public var activeCount: Int {
        activities.count + tagIDs.count + (minimumRating > 0 ? 1 : 0) + (onlyWithPhoto ? 1 : 0)
    }

    public var isNarrowing: Bool { activeCount > 0 || !SearchText.terms(search).isEmpty }

    public mutating func clear() {
        let kept = (showsArchive, order)
        self = JournalFilter()
        (showsArchive, order) = kept
    }

    public mutating func toggle(_ activity: Activity) {
        if activities.remove(activity) == nil { activities.insert(activity) }
    }

    public mutating func toggle(tag id: UUID) {
        if tagIDs.remove(id) == nil { tagIDs.insert(id) }
    }

    /// One statement for every combination. Lists travel as one bound JSON value, so their length never changes the SQL.
    var query: SQL {
        let terms = Self.json(SearchText.terms(search))
        let activities = Self.json(activities.map(\.rawValue).sorted())
        let tags = Self.json(tagIDs.map(\.uuidString).sorted())
        return """
            SELECT entries.*, EXISTS (SELECT 1 FROM photos WHERE photos.id = entries.id) AS hasPhoto
            FROM entries
            WHERE isArchived = \(showsArchive)
              AND rating >= \(minimumRating)
              AND (\(self.activities.isEmpty) OR activity IN (SELECT value FROM json_each(\(activities))))
              AND (\(tagIDs.isEmpty) OR EXISTS (
                SELECT 1 FROM entry_tags WHERE entryID = entries.id AND tagID IN (SELECT value FROM json_each(\(tags)))))
              AND (\(!onlyWithPhoto) OR EXISTS (SELECT 1 FROM photos WHERE photos.id = entries.id))
              AND NOT EXISTS (
                SELECT 1 FROM json_each(\(terms)) AS term
                WHERE instr(entries.searchText, term.value) = 0 AND NOT EXISTS (
                  SELECT 1 FROM entry_tags JOIN tags ON tags.id = entry_tags.tagID
                  WHERE entry_tags.entryID = entries.id AND instr(tags.searchText, term.value) > 0))
            ORDER BY isPinned DESC, \(raw: order.clause)
            """
    }

    private static func json(_ values: [String]) -> String {
        // An array of strings always encodes.
        String(decoding: (try? JSONEncoder().encode(values)) ?? Data("[]".utf8), as: UTF8.self)
    }
}

/// The list as it shows: pinned entries first, then a section for each month.
public struct JournalSection: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case pinned
        /// The first instant of the month.
        case month(Date)
        /// Sorted by a measure, where months would say nothing.
        case ranked
    }

    public let kind: Kind
    public let rows: [JournalRow]

    public var id: Kind { kind }
    public var distance: Double { rows.reduce(0) { $0 + $1.entry.distance } }

    public static func sections(of rows: [JournalRow], order: JournalFilter.Order, calendar: Calendar) -> [JournalSection] {
        var sections: [JournalSection] = []
        let pinned = rows.filter(\.entry.isPinned)
        let others = rows.filter { !$0.entry.isPinned }
        if !pinned.isEmpty { sections.append(JournalSection(kind: .pinned, rows: pinned)) }
        guard order.isByDate else {
            return others.isEmpty ? sections : sections + [JournalSection(kind: .ranked, rows: others)]
        }
        // The rows arrive in order, so each month is one run.
        var month: Date?, run: [JournalRow] = []
        func close() {
            if let month, !run.isEmpty { sections.append(JournalSection(kind: .month(month), rows: run)) }
            run = []
        }
        for row in others {
            let start = calendar.dateInterval(of: .month, for: row.entry.startedAt)?.start ?? row.entry.startedAt
            if start != month {
                close()
                month = start
            }
            run.append(row)
        }
        close()
        return sections
    }
}
