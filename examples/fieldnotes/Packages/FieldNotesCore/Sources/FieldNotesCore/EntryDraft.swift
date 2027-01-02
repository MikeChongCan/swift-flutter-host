import Foundation

/// What the editor changes. Nothing reaches the database before the draft is valid.
public struct EntryDraft: Identifiable, Equatable, Sendable {
    public enum Problem: Hashable, Sendable {
        case missingTitle, startsInFuture, photoTooLarge
    }

    public enum PhotoChange: Equatable, Sendable {
        case keep, remove
        case replace(Data)
    }

    /// Identifies the visit to the editor, not the entry: reopening an entry starts a new draft.
    public let id = UUID()
    public let original: Entry?
    public var title: String
    public var place: String
    public var notes: String
    public var activity: Activity
    public var weather: Weather
    public var startedAt: Date
    public var duration: Double
    public var distance: Double
    public var elevationGain: Double
    public var temperature: Double?
    public var rating: Int
    public var tagIDs: Set<UUID>
    public var photo = PhotoChange.keep

    /// A new entry for now, rounded down to five minutes as people note it.
    public init(now: Date, title: String = "", activity: Activity = .hike) {
        original = nil
        self.title = title
        place = ""
        notes = ""
        self.activity = activity
        weather = .clear
        startedAt = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 300).rounded(.down) * 300)
        duration = 3600
        distance = 0
        elevationGain = 0
        rating = 0
        tagIDs = []
    }

    public init(editing entry: Entry, tagIDs: Set<UUID>) {
        original = entry
        title = entry.title
        place = entry.place
        notes = entry.notes
        activity = entry.activity
        weather = entry.weather
        startedAt = entry.startedAt
        duration = entry.duration
        distance = entry.distance
        elevationGain = entry.elevationGain
        temperature = entry.temperature
        rating = entry.rating
        self.tagIDs = tagIDs
    }

    public var isNew: Bool { original == nil }

    public func problems(now: Date) -> Set<Problem> {
        var found: Set<Problem> = []
        if Self.trimmed(title).isEmpty { found.insert(.missingTitle) }
        // A minute of grace: the date picker has no seconds.
        if startedAt > now.addingTimeInterval(60) { found.insert(.startsInFuture) }
        if case .replace(let data) = photo, data.count > EntryPhoto.maximumBytes { found.insert(.photoTooLarge) }
        return found
    }

    /// Whether closing the editor would lose something.
    public func differs(from other: EntryDraft) -> Bool {
        entry(now: startedAt) != other.entry(now: startedAt, id: entryID) || tagIDs != other.tagIDs || photo != other.photo
    }

    /// The id a new entry will get is known from the start, so that saving twice cannot make two entries.
    public var entryID: UUID { original?.id ?? id }

    public func entry(now: Date) -> Entry { entry(now: now, id: entryID) }

    private func entry(now: Date, id: UUID) -> Entry {
        Entry(
            id: id, title: Self.trimmed(title), place: Self.trimmed(place), notes: Self.trimmed(notes),
            activity: activity, weather: weather, startedAt: startedAt,
            duration: max(0, duration), distance: max(0, distance), elevationGain: max(0, elevationGain), temperature: temperature,
            rating: min(max(rating, Entry.ratingRange.lowerBound), Entry.ratingRange.upperBound),
            isPinned: original?.isPinned ?? false, isArchived: original?.isArchived ?? false,
            createdAt: original?.createdAt ?? now, updatedAt: now
        )
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
