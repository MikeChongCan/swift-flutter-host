import Foundation
import _SwiftUICore

/// Exercise the environment of a live view. Neither the calendar nor the
/// formatter below is told which zone to use.
struct TimeZoneChecks: View {
    @Environment(\.timeZone) private var zone
    @Environment(\.calendar) private var calendar

    var body: some View {
        Text(verbatim: sample)
    }

    private var sample: String {
        let current = TimeZone.current
        let version = TimeZone.timeZoneDataVersion
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "Z"
        let dates = [1768478400, 1784116800, 1800014400, 1815652800].map { Date(timeIntervalSince1970: Double($0)) }
        let offsets = dates.map { current.secondsFromGMT(for: $0) }
        let strings = dates.map { formatter.string(from: $0) }
        let expected = offsets.map { seconds in
            (seconds < 0 ? "-" : "+") + String(format: "%02d%02d", abs(seconds) / 3600, abs(seconds) / 60 % 60)
        }
        let local = [zone, calendar.timeZone, Calendar.current.timeZone]
        let agreement = local.allSatisfy { value in dates.map { value.secondsFromGMT(for: $0) } == offsets }
        let environment = ProcessInfo.processInfo.environment
        let requested = environment["TZFILE"].flatMap { TimeZone(identifier: $0) }
        var correct = agreement && strings == expected && (requested == nil || requested == current)
        if ["America/Edmonton", "America/Winnipeg", "America/Vancouver"].contains(current.identifier) {
            correct = correct && local.allSatisfy { $0 == current } && formatter.timeZone == current
        }
        #if os(Android) || os(Windows)
        correct = correct && version >= "2026f"
        #endif
        #if os(Android)
        correct = correct && requested != nil && version == environment["SWIFT_HOST_ZONE_RULES"]
        #endif
        let name = formatter.timeZone?.identifier ?? "-"
        return "zone \(current.identifier) \(correct ? "OK" : "mismatch") \(version) \(strings.joined(separator: " ")) view=\(zone.identifier) calendar=\(calendar.timeZone.identifier) formatter=\(name)"
    }
}
