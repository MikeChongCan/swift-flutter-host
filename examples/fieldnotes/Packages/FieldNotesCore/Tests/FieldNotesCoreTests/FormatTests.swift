import Foundation
import Testing
@testable import FieldNotesCore

@Suite struct UnitTests {
    @Test func conversionsGoBothWays() {
        for units in UnitSystem.allCases {
            for value in [0, 1, 12.345, 4810] {
                #expect(abs(units.meters(fromDistance: units.distance(fromMeters: value)) - value) < 1e-9)
                #expect(abs(units.meters(fromElevation: units.elevation(fromMeters: value)) - value) < 1e-9)
                #expect(abs(units.celsius(fromTemperature: units.temperature(fromCelsius: value)) - value) < 1e-9)
            }
        }
        #expect(UnitSystem.imperial.temperature(fromCelsius: -40) == -40)
        #expect(abs(UnitSystem.imperial.distance(fromMeters: 42_195) - 26.2188) < 1e-4)
        #expect(abs(UnitSystem.imperial.elevation(fromMeters: 8848.86) - 29_031.7) < 0.1)
    }

    @Test func textFollowsTheRegion() {
        #expect(UnitSystem.metric.distanceText(12_440, locale: english) == "12.4 km")
        #expect(UnitSystem.metric.distanceText(12_440, locale: Locale(identifier: "de_DE")) == "12,4 km")
        #expect(UnitSystem.imperial.distanceText(1609.344, locale: english) == "1 mi")
        #expect(UnitSystem.metric.distanceText(123_456, locale: english) == "123 km")
        #expect(UnitSystem.metric.elevationText(1480, locale: english) == "1,480 m")
        #expect(UnitSystem.imperial.temperatureText(-2, locale: english) == "28 °F")
        #expect(UnitSystem.metric.speedText(2.5, locale: english) == "9 km/h")
    }

    @Test func typedDistances() {
        let metric = UnitSystem.metric
        #expect(metric.meters(fromField: " 12.5 ", locale: english) == 12_500)
        #expect(metric.meters(fromField: "12,5", locale: english) == 12_500)
        #expect(metric.meters(fromField: "１２", locale: english) == 12_000)
        #expect(metric.meters(fromField: "", locale: english) == 0)
        for text in ["abc", "-3", "1.2.3", "1,000.5", "1e3", "99999", "."] {
            #expect(metric.meters(fromField: text, locale: english) == nil, "\(text)")
        }
        #expect(metric.distanceField(0, locale: english) == "")
        #expect(metric.distanceField(1_234_560, locale: english) == "1234.56")
    }

    @Test func durations() {
        #expect(DurationText.clock(3900) == "1:05")
        #expect(DurationText.clock(3599) == "1:00")
        #expect(DurationText.clock(-5) == "0:00")
        #expect(DurationText.parts(5400) == (1, 30))
    }

    @Test func speedOnlyWhereItSaysSomething() {
        var entry = Entry(title: "x", activity: .run, startedAt: day(2026, 1, 1), duration: 1000, distance: 2500)
        #expect(entry.speed == 2.5)
        entry.activity = .camp
        #expect(entry.speed == nil)
        entry.activity = .run
        entry.duration = 0
        #expect(entry.speed == nil)
    }

    @Test func theFirstLaunchPicksTheUnitsOfTheRegion() {
        #expect(Preferences.initial(for: Locale(identifier: "en_US")).units == .imperial)
        #expect(Preferences.initial(for: Locale(identifier: "zh_CN")).units == .metric)
    }
}

@Suite struct ExportTests {
    private var contents: JournalContents {
        let tag = Tag(name: "A_b", color: .sun)
        return JournalContents(entries: [
            .init(entry: Entry(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, title: "# Not a *heading*", place: "Here", notes: "- no list\n2 < 3", activity: .ski,
                               weather: .snow, startedAt: day(2026, 1, 2, 9, 5), duration: 3900, distance: 12_440, elevationGain: 300,
                               temperature: -3, rating: 4), tagIDs: [tag.id]),
            .init(entry: Entry(title: "Bare", startedAt: day(2026, 1, 1)))
        ], tags: [tag])
    }

    @Test func markdownKeepsTheWordsOfTheUser() {
        let text = JournalExport(contents: contents, locale: english, timeZone: utc.timeZone).markdown()
        #expect(text.hasPrefix("# Field Notes\n\n## \\# Not a \\*heading\\*\n\n- **Date**: January 2, 2026"))
        #expect(text.contains("- **Weather**: Snow, -3 °C\n- **Distance**: 12.4 km\n- **Elevation gain**: 300 m\n- **Time**: 1:05\n- **Rating**: 4/5\n- **Tags**: A\\_b\n"))
        #expect(text.contains("\n\n\\- no list\n2 \\< 3\n"))
        // An entry without measures does not list zeros.
        let bare = text.components(separatedBy: "## Bare")[1]
        #expect(!bare.contains("Distance") && !bare.contains("Rating"))
    }

    @Test func markdownSpeaksTheUnitsAndTheLanguageOfTheApp() {
        var labels = ExportLabels()
        labels.distance = "距离"
        labels.activityName = { _ in "滑雪" }
        let text = JournalExport(contents: contents, units: .imperial, labels: labels, locale: english, timeZone: utc.timeZone).markdown()
        #expect(text.contains("- **距离**: 7.7 mi"))
        #expect(text.contains("- **Activity**: 滑雪"))
        #expect(text.contains("27 °F"))
    }

    @Test func jsonIsMetricAndReadsBack() throws {
        let text = try JournalExport(contents: contents, units: .imperial, locale: english).text(.json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(JournalExport.File.self, from: Data(text.utf8))
        #expect(file.version == 1)
        #expect(file.entries.count == 2)
        #expect(file.entries[0].distanceMeters == 12_440)
        #expect(file.entries[0].startedAt == day(2026, 1, 2, 9, 5))
        #expect(file.entries[0].tags == ["A_b"])
        #expect(file.entries[0].title == "# Not a *heading*")
        #expect(file.entries[1].temperatureCelsius == nil)
        #expect(text.contains("\"startedAt\" : \"2026-01-02T09:05:00Z\""))
    }
}

@Suite struct DeepLinkTests {
    private func link(_ text: String) -> DeepLink? { URL(string: text).flatMap(DeepLink.init) }

    @Test func goodLinks() {
        let id = UUID()
        #expect(link("fieldnotes://entry/\(id.uuidString)") == .entry(id))
        #expect(link("FieldNotes://ENTRY/\(id.uuidString.lowercased())/") == .entry(id))
        #expect(link("fieldnotes://new") == .new(title: "", activity: nil))
        #expect(link("fieldnotes://new?activity=ride&title=Caf%C3%A9%20ride") == .new(title: "Café ride", activity: .ride))
    }

    @Test func badLinks() {
        for text in ["https://entry/\(UUID())", "fieldnotes://entry", "fieldnotes://entry/12", "fieldnotes://entry/\(UUID())/more",
                     "fieldnotes://new/extra", "fieldnotes://new?activity=flying", "fieldnotes://delete", "fieldnotes:new"] {
            #expect(link(text) == nil, "\(text)")
        }
        let long = String(repeating: "a", count: 5000)
        #expect(link("fieldnotes://new?title=\(long)") == .new(title: String(long.prefix(200)), activity: nil))
    }

    @Test func linksReadTheirOwnURL() {
        for link in [DeepLink.entry(UUID()), .new(title: "", activity: nil), .new(title: "A & B? 松", activity: .camp)] {
            #expect(DeepLink(link.url) == link)
        }
    }
}

@Suite struct DraftTests {
    @Test func aNewDraftStartsOnFiveMinutes() {
        let draft = EntryDraft(now: day(2026, 5, 1, 12, 34))
        #expect(draft.startedAt == day(2026, 5, 1, 12, 30))
        #expect(draft.isNew)
        #expect(draft.entryID == draft.id)
    }

    @Test func onlyRealChangesCount() {
        let entry = Entry(title: "Same", startedAt: day(2026, 5, 1))
        let original = EntryDraft(editing: entry, tagIDs: [])
        var edit = original
        #expect(!edit.differs(from: original))
        edit.title = "Same  "
        #expect(!edit.differs(from: original))
        edit.rating = 2
        #expect(edit.differs(from: original))
        edit = original
        edit.photo = .remove
        #expect(edit.differs(from: original))
        edit = original
        edit.tagIDs = [UUID()]
        #expect(edit.differs(from: original))
    }

    @Test func reopeningAnEntryIsANewVisit() {
        let entry = Entry(title: "Same", startedAt: day(2026, 5, 1))
        #expect(EntryDraft(editing: entry, tagIDs: []).id != EntryDraft(editing: entry, tagIDs: []).id)
        #expect(EntryDraft(editing: entry, tagIDs: []).entryID == entry.id)
    }

    @Test func valuesStayInTheirLimits() {
        let entry = draft("  Trim me ") { $0.rating = 9; $0.distance = -1; $0.duration = -1; $0.elevationGain = -1 }.entry(now: day(2026, 5, 1))
        #expect(entry.title == "Trim me")
        #expect(entry.rating == 5)
        #expect(entry.distance == 0 && entry.duration == 0 && entry.elevationGain == 0)
    }
}

@Suite struct ReminderTests {
    @Test func theNextDateFollowsTheSchedule() {
        let wednesday = day(2026, 5, 20, 15)
        var schedule = ReminderSchedule(frequency: .weekly, weekday: 1, hour: 19, minute: 30)
        #expect(schedule.nextDate(after: wednesday, calendar: utc) == day(2026, 5, 24, 19, 30))
        schedule.frequency = .daily
        #expect(schedule.dateComponents.weekday == nil)
        #expect(schedule.nextDate(after: wednesday, calendar: utc) == day(2026, 5, 20, 19, 30))
        schedule.setTimeOfDay(day(2026, 1, 1, 6, 15), calendar: utc)
        #expect(schedule.nextDate(after: wednesday, calendar: utc) == day(2026, 5, 21, 6, 15))
        #expect(schedule.timeOfDay(on: wednesday, calendar: utc) == day(2026, 5, 20, 6, 15))
    }
}

@Suite struct RidgelineTests {
    @Test func theSameEntryHasTheSameMountains() {
        let id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        func ridge(_ id: UUID, climb: Double = 500, hour: Int = 12) -> Ridgeline {
            Ridgeline(id: id, startedAt: day(2026, 5, 1, hour), elevationGain: climb, calendar: utc)
        }
        #expect(ridge(id) == ridge(id))
        #expect(ridge(id) != ridge(UUID()))
        #expect(ridge(id).layers.count == 4)
        #expect(ridge(id, climb: 1e9).layers.joined().allSatisfy { (0...1).contains($0) })
        // The first value is part of the look of every shared picture: a change here changes all journals.
        #expect(abs(ridge(id).layers[0][0] - ridge(id, hour: 20).layers[0][0]) < 1e-12)
        #expect([3, 6, 12, 18, 23].map { ridge(id, hour: $0).light } == [.night, .dawn, .day, .dusk, .night])
    }
}
