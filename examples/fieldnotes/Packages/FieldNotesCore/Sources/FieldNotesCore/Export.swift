import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown, json

    public var id: String { rawValue }
    public var fileName: String { self == .markdown ? "field-notes.md" : "field-notes.json" }
}

public struct ExportedJournal: Equatable, Sendable {
    public let text: String
    public let entryCount: Int
}

/// The words in the Markdown file. The app passes its own language.
public struct ExportLabels: Sendable {
    public var title = "Field Notes"
    public var date = "Date"
    public var place = "Place"
    public var activity = "Activity"
    public var weather = "Weather"
    public var distance = "Distance"
    public var elevation = "Elevation gain"
    public var duration = "Time"
    public var rating = "Rating"
    public var tags = "Tags"
    public var activityName: @Sendable (Activity) -> String = { $0.rawValue.capitalized }
    public var weatherName: @Sendable (Weather) -> String = { $0.rawValue.capitalized }

    public init() {}
}

public struct JournalExport: Sendable {
    public let contents: JournalContents
    public var units: UnitSystem
    public var labels: ExportLabels
    public var locale: Locale
    public var timeZone: TimeZone

    public init(contents: JournalContents, units: UnitSystem = .metric, labels: ExportLabels = ExportLabels(),
                locale: Locale = .current, timeZone: TimeZone = .current) {
        self.contents = contents
        self.units = units
        self.labels = labels
        self.locale = locale
        self.timeZone = timeZone
    }

    public func text(_ format: ExportFormat) throws -> String {
        switch format {
        case .markdown: markdown()
        case .json: try json()
        }
    }

    // MARK: Markdown

    public func markdown() -> String {
        var lines = ["# \(Self.escape(labels.title))"]
        for item in contents.entries {
            lines += ["", "## \(Self.escape(item.entry.title))", ""]
            lines += facts(of: item).map { "- **\(Self.escape($0))**: \(Self.escape($1))" }
            if !item.entry.notes.isEmpty { lines += ["", Self.escapeBlock(item.entry.notes)] }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func facts(of item: JournalContents.Item) -> [(String, String)] {
        let entry = item.entry
        var style = Date.FormatStyle(date: .long, time: .shortened, locale: locale)
        style.timeZone = timeZone
        var weather = labels.weatherName(entry.weather)
        if let temperature = entry.temperature { weather += ", \(units.temperatureText(temperature, locale: locale))" }
        var facts = [(labels.date, entry.startedAt.formatted(style))]
        if !entry.place.isEmpty { facts.append((labels.place, entry.place)) }
        facts.append((labels.activity, labels.activityName(entry.activity)))
        facts.append((labels.weather, weather))
        if entry.distance > 0 { facts.append((labels.distance, units.distanceText(entry.distance, locale: locale))) }
        if entry.elevationGain > 0 { facts.append((labels.elevation, units.elevationText(entry.elevationGain, locale: locale))) }
        if entry.duration > 0 { facts.append((labels.duration, DurationText.clock(entry.duration))) }
        if entry.rating > 0 { facts.append((labels.rating, "\(entry.rating)/\(Entry.ratingRange.upperBound)")) }
        let tags = contents.tagNames(of: item)
        if !tags.isEmpty { facts.append((labels.tags, tags.joined(separator: ", "))) }
        return facts
    }

    /// The user's words stay words: `*` and `#` must not become formatting.
    private static func escape(_ text: String) -> String {
        var result = ""
        for character in text.replacingOccurrences(of: "\n", with: " ") {
            if "\\`*_[]<>#|".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// Notes keep their lines. A line that starts like a list or a heading is meant that way by nobody but the parser.
    private static func escapeBlock(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let escaped = escape(String(line))
            return escaped.first == "-" || escaped.first == "+" ? "\\" + escaped : escaped
        }.joined(separator: "\n")
    }

    // MARK: JSON

    /// The file format, apart from the database records: a new column must not change files that exist.
    struct File: Codable, Equatable {
        struct Item: Codable, Equatable {
            let id: UUID
            let title: String
            let place: String
            let notes: String
            let activity: Activity
            let weather: Weather
            let startedAt: Date
            let durationSeconds: Double
            let distanceMeters: Double
            let elevationGainMeters: Double
            let temperatureCelsius: Double?
            let rating: Int
            let isPinned: Bool
            let isArchived: Bool
            let tags: [String]
        }

        let version: Int
        let entries: [Item]
    }

    /// Metric and UTC, whatever the settings say: programs read this.
    public func json() throws -> String {
        let file = File(version: 1, entries: contents.entries.map { item in
            let entry = item.entry
            return File.Item(
                id: entry.id, title: entry.title, place: entry.place, notes: entry.notes,
                activity: entry.activity, weather: entry.weather, startedAt: entry.startedAt,
                durationSeconds: entry.duration, distanceMeters: entry.distance, elevationGainMeters: entry.elevationGain,
                temperatureCelsius: entry.temperature, rating: entry.rating,
                isPinned: entry.isPinned, isArchived: entry.isArchived, tags: contents.tagNames(of: item)
            )
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(file), as: UTF8.self)
    }
}
