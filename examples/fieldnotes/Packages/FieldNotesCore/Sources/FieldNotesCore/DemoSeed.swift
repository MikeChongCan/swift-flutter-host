import Foundation

/// A year of outings at invented places. Ids, dates and texts are the same on every run and every platform.
public enum DemoSeed {
    public static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["FIELDNOTES_DEMO"] == "1"
            || ProcessInfo.processInfo.arguments.contains("FIELDNOTES_DEMO=1")
    }

    /// Demo mode's "now": 2026-10-18 16:00 UTC.
    public static let date = Date(timeIntervalSince1970: 1_792_339_200)

    private static let tags = [
        Tag(id: id(201), name: "Summit", color: .clay),
        Tag(id: id(202), name: "With friends", color: .sun),
        Tag(id: id(203), name: "Solo", color: .lake),
        Tag(id: id(204), name: "Sunrise", color: .dusk),
        Tag(id: id(205), name: "Forest", color: .moss)
    ]
    private static let summit = 0, friends = 1, solo = 2, sunrise = 3, forest = 4

    public static func contents(endingAt end: Date = date, calendar: Calendar = .current) -> JournalContents {
        let today = calendar.startOfDay(for: end)
        let entries = samples.enumerated().map { index, sample in
            let day = calendar.date(byAdding: .day, value: -sample.daysAgo, to: today) ?? today
            let start = calendar.date(byAdding: .minute, value: sample.start, to: day) ?? day
            return JournalContents.Item(
                entry: Entry(
                    id: id(UInt8(index + 1)), title: sample.title, place: sample.place, notes: sample.notes,
                    activity: sample.activity, weather: sample.weather, startedAt: start,
                    duration: Double(sample.minutes) * 60, distance: sample.kilometers * 1000, elevationGain: sample.climb,
                    temperature: sample.temperature, rating: sample.rating,
                    isPinned: sample.isPinned, isArchived: sample.isArchived
                ),
                tagIDs: sample.tags.map { tags[$0].id }
            )
        }
        return JournalContents(entries: entries, tags: tags)
    }

    private struct Sample {
        let daysAgo: Int
        /// Minutes after midnight.
        let start: Int
        let activity: Activity
        let title: String
        let place: String
        let weather: Weather
        let temperature: Double?
        let kilometers: Double
        let climb: Double
        let minutes: Int
        let rating: Int
        var tags: [Int] = []
        var isPinned = false
        var isArchived = false
        let notes: String
    }

    private static let samples: [Sample] = [
        Sample(daysAgo: 1, start: 7 * 60 + 10, activity: .hike, title: "First snow on Larch Ridge", place: "Larch Ridge, north trail",
               weather: .snow, temperature: -2, kilometers: 12.4, climb: 860, minutes: 285, rating: 5, tags: [summit, friends],
               notes: "The larches were still gold under the snow. We had the ridge to ourselves until noon.\n\nMicrospikes from the second bridge on. Tea at the cairn, then down the east side before the wind picked up."),
        Sample(daysAgo: 3, start: 17 * 60 + 40, activity: .run, title: "Reservoir loop", place: "Miller Reservoir",
               weather: .clear, temperature: 9, kilometers: 8.2, climb: 64, minutes: 44, rating: 4, tags: [solo],
               notes: "Easy pace, last light on the water. The boardwalk is closed for repairs until November."),
        Sample(daysAgo: 6, start: 6 * 60 + 25, activity: .wildlife, title: "Cranes at the marsh", place: "Otter Marsh blind",
               weather: .fog, temperature: 4, kilometers: 2.1, climb: 5, minutes: 130, rating: 5, tags: [sunrise, solo], isPinned: true,
               notes: "Heard them long before the fog lifted. Forty-one sandhill cranes, two of them young.\n\nBring the long lens next time and come before six."),
        Sample(daysAgo: 9, start: 9 * 60, activity: .ride, title: "Gravel to Fern Hollow", place: "Fern Hollow road",
               weather: .cloudy, temperature: 12, kilometers: 46.8, climb: 520, minutes: 165, rating: 4, tags: [friends],
               notes: "New tires, no flats. The bakery at the crossroads opens at ten, so start later."),
        Sample(daysAgo: 15, start: 8 * 60 + 15, activity: .hike, title: "Three Lakes in autumn", place: "Three Lakes basin",
               weather: .clear, temperature: 11, kilometers: 17.9, climb: 740, minutes: 360, rating: 5, tags: [friends, forest],
               notes: "Lunch at the middle lake. The water was so still that the photos look upside down."),
        Sample(daysAgo: 21, start: 16 * 60, activity: .camp, title: "Night at Stone Creek", place: "Stone Creek, site 7",
               weather: .clear, temperature: 3, kilometers: 3.4, climb: 110, minutes: 960, rating: 4, tags: [friends],
               notes: "Cold and clear, and the whole Milky Way. The stove needs a new seal."),
        Sample(daysAgo: 27, start: 7 * 60, activity: .run, title: "Long run by the canal", place: "Old canal path",
               weather: .rain, temperature: 10, kilometers: 21.1, climb: 40, minutes: 118, rating: 3, tags: [solo],
               notes: "Rain from kilometer four. Felt strong anyway until eighteen."),
        Sample(daysAgo: 36, start: 10 * 60, activity: .paddle, title: "Around Heron Island", place: "Blackwater Lake",
               weather: .wind, temperature: 17, kilometers: 9.6, climb: 0, minutes: 155, rating: 4, tags: [friends],
               notes: "Headwind on the way back. The lee side of the island is the better lunch spot."),
        Sample(daysAgo: 44, start: 5 * 60 + 30, activity: .hike, title: "Sunrise from Anvil Peak", place: "Anvil Peak",
               weather: .clear, temperature: 6, kilometers: 14.2, climb: 1240, minutes: 390, rating: 5, tags: [summit, sunrise],
               notes: "Left the car at two with headlamps. The sun came up exactly behind the south tower."),
        Sample(daysAgo: 52, start: 18 * 60, activity: .ride, title: "Evening hill repeats", place: "Quarry Hill",
               weather: .clear, temperature: 22, kilometers: 28.5, climb: 690, minutes: 84, rating: 3, tags: [solo],
               notes: "Six times up. The fourth is always the worst."),
        Sample(daysAgo: 63, start: 11 * 60, activity: .hike, title: "Blueberries on Moss Knob", place: "Moss Knob",
               weather: .cloudy, temperature: 19, kilometers: 7.3, climb: 310, minutes: 210, rating: 4, tags: [friends, forest],
               notes: "Two liters of berries, one liter reached home."),
        Sample(daysAgo: 78, start: 9 * 60 + 20, activity: .paddle, title: "Down the Silverthread", place: "Silverthread River",
               weather: .clear, temperature: 24, kilometers: 18.7, climb: 0, minutes: 250, rating: 5, tags: [friends],
               notes: "Low water after the second bridge, we dragged the boats twice. A kingfisher led the way for a mile."),
        Sample(daysAgo: 96, start: 6 * 60, activity: .hike, title: "Glass Pass and back", place: "Glass Pass",
               weather: .wind, temperature: 8, kilometers: 22.6, climb: 1480, minutes: 540, rating: 5, tags: [summit, solo],
               notes: "The longest day of the year, used all of it. Snow bridge over the upper creek is gone."),
        Sample(daysAgo: 118, start: 15 * 60, activity: .camp, title: "Family weekend at Pine Flat", place: "Pine Flat",
               weather: .rain, temperature: 13, kilometers: 4.0, climb: 60, minutes: 1380, rating: 3, tags: [friends, forest],
               notes: "It rained, and nobody minded. Pack the big tarp again."),
        Sample(daysAgo: 139, start: 6 * 60 + 45, activity: .wildlife, title: "Warblers in the oaks", place: "Oak Hollow",
               weather: .clear, temperature: 14, kilometers: 3.2, climb: 45, minutes: 145, rating: 4, tags: [sunrise, forest],
               notes: "Nine species before breakfast. The yellow one with the black necklace took twenty minutes to find."),
        Sample(daysAgo: 163, start: 10 * 60 + 30, activity: .ride, title: "Spring century, half of it", place: "River valley road",
               weather: .wind, temperature: 15, kilometers: 81.3, climb: 610, minutes: 232, rating: 4, tags: [friends],
               notes: "Turned around at the ferry. The other half is for September."),
        Sample(daysAgo: 190, start: 8 * 60, activity: .hike, title: "Mud season on the Notch", place: "Notch trail",
               weather: .fog, temperature: 5, kilometers: 10.1, climb: 580, minutes: 255, rating: 2, tags: [solo], isArchived: true,
               notes: "Too early in the year. The trail needs two more dry weeks."),
        Sample(daysAgo: 224, start: 9 * 60 + 45, activity: .ski, title: "Corn snow at Bell Meadow", place: "Bell Meadow",
               weather: .clear, temperature: 1, kilometers: 13.5, climb: 430, minutes: 205, rating: 5, tags: [friends],
               notes: "Perfect from ten to noon, soup after that."),
        Sample(daysAgo: 251, start: 8 * 60 + 30, activity: .ski, title: "Breaking trail to the hut", place: "Birch Hut",
               weather: .snow, temperature: -9, kilometers: 11.8, climb: 620, minutes: 320, rating: 4, tags: [friends, forest],
               notes: "Knee deep. We changed the lead every ten minutes. The hut stove was still warm from the last group."),
        Sample(daysAgo: 289, start: 14 * 60, activity: .run, title: "New Year’s shakeout", place: "Miller Reservoir",
               weather: .cloudy, temperature: -3, kilometers: 6.0, climb: 50, minutes: 36, rating: 3, tags: [solo],
               notes: "Slow, and that was the plan."),
        Sample(daysAgo: 318, start: 12 * 60, activity: .hike, title: "Frozen falls", place: "Lower Hemlock Falls",
               weather: .snow, temperature: -6, kilometers: 5.4, climb: 180, minutes: 140, rating: 4, tags: [forest],
               notes: "The falls are blue inside. Listen for the water behind the ice."),
        Sample(daysAgo: 347, start: 16 * 60 + 20, activity: .wildlife, title: "Owls at dusk", place: "Hemlock Hollow",
               weather: .cloudy, temperature: 2, kilometers: 1.8, climb: 20, minutes: 95, rating: 4, tags: [solo, forest],
               notes: "Two barred owls calling across the hollow. Stood still for half an hour and forgot my feet.")
    ]

    private static func id(_ number: UInt8) -> UUID {
        UUID(uuid: (0xF1, 0xE1, 0xD0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
    }
}
