import Foundation
import LocalData

/// What the day outside was about.
public enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
    case hike, run, ride, paddle, ski, camp, wildlife

    public var id: String { rawValue }

    /// SF Symbols that have a counterpart in the engine's symbol table, so that every platform shows the same idea.
    public var symbolName: String {
        switch self {
        case .hike: "figure.walk"
        case .run: "timer"
        case .ride: "bicycle"
        case .paddle: "drop"
        case .ski: "snowflake"
        case .camp: "flame"
        case .wildlife: "pawprint"
        }
    }

    /// A camp or an hour with the birds has no distance worth a pace.
    public var hasPace: Bool {
        switch self {
        case .hike, .run, .ride, .paddle, .ski: true
        case .camp, .wildlife: false
        }
    }
}

public enum Weather: String, Codable, CaseIterable, Identifiable, Sendable {
    case clear, cloudy, fog, rain, snow, wind

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .clear: "sun.max"
        case .cloudy: "cloud.sun"
        case .fog: "cloud"
        case .rain: "umbrella"
        case .snow: "snowflake"
        case .wind: "wind"
        }
    }
}

/// One outing. Every measure is stored in metric base units; `UnitSystem` converts only for display and input.
public struct Entry: LocalRecord, Equatable, Hashable {
    public static let table = "entries"

    public let id: UUID
    public var title: String
    public var place: String
    public var notes: String
    public var activity: Activity
    public var weather: Weather
    public var startedAt: Date
    /// Seconds.
    public var duration: Double
    /// Meters.
    public var distance: Double
    /// Meters climbed.
    public var elevationGain: Double
    /// Degrees Celsius, nil when nobody looked at a thermometer.
    public var temperature: Double?
    /// 0 means not rated.
    public var rating: Int
    public var isPinned: Bool
    public var isArchived: Bool
    public let createdAt: Date
    public var updatedAt: Date
    /// Title, place and notes in the form that searches compare. The repository keeps it up to date.
    var searchText: String

    public static let ratingRange = 0...5

    public init(
        id: UUID = UUID(), title: String, place: String = "", notes: String = "",
        activity: Activity = .hike, weather: Weather = .clear, startedAt: Date,
        duration: Double = 0, distance: Double = 0, elevationGain: Double = 0, temperature: Double? = nil,
        rating: Int = 0, isPinned: Bool = false, isArchived: Bool = false,
        createdAt: Date? = nil, updatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.place = place
        self.notes = notes
        self.activity = activity
        self.weather = weather
        self.startedAt = startedAt
        self.duration = duration
        self.distance = distance
        self.elevationGain = elevationGain
        self.temperature = temperature
        self.rating = rating
        self.isPinned = isPinned
        self.isArchived = isArchived
        self.createdAt = createdAt ?? startedAt
        self.updatedAt = updatedAt ?? createdAt ?? startedAt
        searchText = SearchText.key(title, place, notes)
    }

    /// Meters per second. Nil where a speed says nothing.
    public var speed: Double? {
        guard activity.hasPace, duration > 0, distance > 0 else { return nil }
        return distance / duration
    }

    mutating func refreshSearchText() {
        searchText = SearchText.key(title, place, notes)
    }
}

/// An entry as the journal lists it. The photo itself stays in the database until a screen shows it.
public struct JournalRow: LocalRecord, Equatable {
    public static let table = Entry.table

    public let entry: Entry
    public let hasPhoto: Bool
    public var id: UUID { entry.id }

    private enum CodingKeys: String, CodingKey { case hasPhoto }

    public init(entry: Entry, hasPhoto: Bool) {
        self.entry = entry
        self.hasPhoto = hasPhoto
    }

    public init(from decoder: any Decoder) throws {
        entry = try Entry(from: decoder)
        hasPhoto = try decoder.container(keyedBy: CodingKeys.self).decode(Bool.self, forKey: .hasPhoto)
    }

    public func encode(to encoder: any Encoder) throws {
        try entry.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hasPhoto, forKey: .hasPhoto)
    }
}

public enum TagColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case moss, lake, clay, dusk, sun, stone

    public var id: String { rawValue }

    /// New tags walk through the colors, so that neighbours differ.
    public static func next(after count: Int) -> TagColor {
        allCases[count % allCases.count]
    }
}

public struct Tag: LocalRecord, Equatable, Hashable {
    public static let table = "tags"

    public let id: UUID
    public var name: String
    public var color: TagColor
    var searchText: String

    public init(id: UUID = UUID(), name: String, color: TagColor) {
        self.id = id
        self.name = name
        self.color = color
        searchText = SearchText.key(name)
    }

    mutating func refreshSearchText() {
        searchText = SearchText.key(name)
    }
}

/// Which entry carries which tag.
public struct EntryTag: LocalRecord, Equatable {
    public static let table = "entry_tags"

    public let id: String
    public let entryID: UUID
    public let tagID: UUID

    public init(entryID: UUID, tagID: UUID) {
        id = "\(entryID.uuidString)/\(tagID.uuidString)"
        self.entryID = entryID
        self.tagID = tagID
    }
}

/// The photo of the entry with the same id.
public struct EntryPhoto: LocalRecord, Equatable {
    public static let table = "photos"
    /// SQLite holds the picture itself, so that one file is the whole journal.
    public static let maximumBytes = 15_000_000

    public let id: UUID
    public var data: Data

    public init(entryID: UUID, data: Data) {
        id = entryID
        self.data = data
    }
}

/// Search ignores case, accents and the width of letters: "cafe" finds "Café".
enum SearchText {
    static func key(_ parts: String...) -> String {
        fold(parts.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    static func terms(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }
}
