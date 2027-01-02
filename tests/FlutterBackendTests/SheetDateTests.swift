import Foundation
import Testing
@testable import FlutterBackend
@_spi(FlutterBackend) @testable import _SwiftUICore

extension SessionTests {
    @Test func compactDateLabelsFollowLocaleAndSystemZone() throws {
        let instant = Date(timeIntervalSince1970: 1_767_312_000) // Midnight UTC
        let host = session(Form { DatePicker("Due", selection: .constant(instant)) })
        defer { host.tearDown() }
        let current = TimeZone.current
        let alternate = try #require(TimeZone(secondsFromGMT: current.secondsFromGMT(for: instant) >= 0 ? -43_200 : 50_400))
        host.graph.setEnvironment {
            $0.calendar = Calendar(identifier: .gregorian)
            $0.timeZone = alternate
        }
        var texts: [Int32: String] = [:]
        var spoken: [Int32: Batch.Spoken] = [:]
        func verify(_ time: Double, zone: TimeZone, locale: Locale) {
            let changes = frame(host, time)
            for id in changes.destroyed {
                texts.removeValue(forKey: id)
                spoken.removeValue(forKey: id)
            }
            texts.merge(changes.texts) { _, new in new }
            spoken.merge(changes.spoken) { _, new in new }
            func label(_ template: String) -> String {
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.calendar = host.graph._environment.calendar
                formatter.timeZone = zone
                formatter.setLocalizedDateFormatFromTemplate(template)
                return formatter.string(from: instant)
            }
            #expect(texts.values.contains(label("yMMMd")))
            #expect(texts.values.contains(label("jmm")))
            #expect(spoken.values.contains { $0.value == label("yMMMMEEEEd") })
        }

        host.setLocale("en-US")
        verify(100, zone: alternate, locale: Locale(identifier: "en-US"))
        host.setLocale("fr-FR")
        verify(101, zone: alternate, locale: Locale(identifier: "fr-FR"))
        // The host resets the environment before posting NSSystemTimeZoneDidChange.
        HostTimeZone.follow(session: host)
        verify(102, zone: current, locale: Locale(identifier: "fr-FR"))
    }
}
