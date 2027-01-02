import FieldNotesCore
import Foundation

/// The app's words in the language of the user. The catalog is a resource of this package, not of the app.
func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

extension Activity {
    var name: String {
        switch self {
        case .hike: localized("Hike")
        case .run: localized("Run")
        case .ride: localized("Ride")
        case .paddle: localized("Paddle")
        case .ski: localized("Ski")
        case .camp: localized("Camp")
        case .wildlife: localized("Wildlife")
        }
    }
}

extension Weather {
    var name: String {
        switch self {
        case .clear: localized("Clear")
        case .cloudy: localized("Cloudy")
        case .fog: localized("Fog")
        case .rain: localized("Rain")
        case .snow: localized("Snow")
        case .wind: localized("Wind")
        }
    }
}

extension TagColor {
    var name: String {
        switch self {
        case .moss: localized("Moss")
        case .lake: localized("Lake")
        case .clay: localized("Clay")
        case .dusk: localized("Dusk")
        case .sun: localized("Sun")
        case .stone: localized("Stone")
        }
    }
}

extension JournalFilter.Order {
    var name: String {
        switch self {
        case .newest: localized("Newest first")
        case .oldest: localized("Oldest first")
        case .longest: localized("Longest first")
        case .highest: localized("Most climbing first")
        case .bestRated: localized("Best rated first")
        }
    }
}

extension Appearance {
    var name: String {
        switch self {
        case .system: localized("System")
        case .light: localized("Light")
        case .dark: localized("Dark")
        }
    }
}

extension UnitSystem {
    var name: String { self == .metric ? localized("Kilometers") : localized("Miles") }
}

extension ReminderSchedule.Frequency {
    var name: String { self == .daily ? localized("Every day") : localized("Every week") }
}

extension JournalProblem {
    var text: String {
        switch self {
        case .journal(.invalidDraft): localized("The entry is not complete.")
        case .journal(.emptyTagName): localized("A tag needs a name.")
        case .journal(.duplicateTag(let name)): localized("You already have a tag named \(name).")
        case .journal(.entryNotFound): localized("The entry is no longer in the journal.")
        case .system(let words): words
        }
    }
}

extension ExportLabels {
    /// The headings of the Markdown file, as the screens call them.
    static var localizedLabels: ExportLabels {
        var labels = ExportLabels()
        labels.title = localized("Field Notes")
        labels.date = localized("Date")
        labels.place = localized("Place")
        labels.activity = localized("Activity")
        labels.weather = localized("Weather")
        labels.distance = localized("Distance")
        labels.elevation = localized("Elevation gain")
        labels.duration = localized("Time")
        labels.rating = localized("Rating")
        labels.tags = localized("Tags")
        labels.activityName = { $0.name }
        labels.weatherName = { $0.name }
        return labels
    }
}

/// "2 h 05 min", or only the part that is there.
func durationText(_ seconds: Double) -> String {
    let (hours, minutes) = DurationText.parts(seconds)
    if hours == 0 { return localized("\(minutes) min") }
    return minutes == 0 ? localized("\(hours) h") : localized("\(hours) h \(minutes) min")
}

extension Date {
    func dayText(_ locale: Locale) -> String {
        formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    func dayAndTimeText(_ locale: Locale) -> String {
        formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }

    func monthText(_ locale: Locale) -> String {
        formatted(.dateTime.year().month(.wide).locale(locale))
    }
}
