import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore
#if os(Android)
import Android
#elseif os(Windows)
import WinSDK
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@MainActor private final class ZoneText: TextMeasuring {
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize? {
        TextSize(width: 120, height: 20, firstBaseline: 15, lineHeight: 20)
    }
}

private struct ZoneView: View {
    // Keep the same text across both frames so rebuilding the body cannot fix a stale string.
    private let time = Text(Date(timeIntervalSince1970: 0), style: .time)
    @Environment(\.timeZone) private var zone
    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack {
            Text(verbatim: zone.identifier)
            Text(verbatim: "calendar \(calendar.timeZone.identifier)")
            Text(Date(timeIntervalSince1970: 0), format: Date.FormatStyle(date: .omitted, time: .standard))
            time
        }
    }
}

@MainActor @Suite(.serialized)
struct TimeZoneTests {
    @Test func androidIdentifiers() {
        for (id, offset) in [("GMT+0200", 7200), ("GMT+02:00", 7200), ("GMT-0330", -12600), ("Asia/Tokyo", 32400), ("Etc/UTC", 0)] {
            #expect(TimeZone(identifier: id)?.secondsFromGMT() == offset)
        }
    }

    private func setZone(_ id: String?) {
        #if os(Windows)
        #expect(_putenv_s("TZFILE", id ?? "") == 0)
        #else
        if let id { setenv("TZFILE", id, 1) } else { unsetenv("TZFILE") }
        #endif
    }

    private func withZone(_ id: String, _ body: () -> Void) {
        let previous = ProcessInfo.processInfo.environment["TZFILE"]
        let original = NSTimeZone.default
        let previousDefault = HostTimeZone.defaults
        defer {
            setZone(previous)
            NSTimeZone.resetSystemTimeZone()
            NSTimeZone.default = TimeZoneDefaults.supported(original) ?? TimeZone(secondsFromGMT: original.secondsFromGMT())!
            HostTimeZone.defaults = previousDefault
        }
        setZone(id)
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = TimeZone(secondsFromGMT: 0)!
        HostTimeZone.defaults = TimeZoneDefaults()
        HostTimeZone.defaults.install(TimeZone.current, log: { _ in })
        body()
    }

    @Test func followsTwice() {
        withZone("Etc/UTC") {
            for id in ["Asia/Tokyo", "America/Phoenix"] {
                setZone(id)
                HostTimeZone.follow(session: nil)
                let zone = TimeZone(identifier: id)!
                #expect(TimeZone.current == zone)
                #expect(Calendar.current.timeZone == zone)
                #expect(EnvironmentValues().timeZone == zone)
                #expect(EnvironmentValues().calendar.timeZone == zone)
                #expect(Date.FormatStyle().timeZone.identifier == id)
                #expect(DateFormatter().timeZone == zone)
            }
        }
    }

    @Test func defaultFormatterAndEnvironmentUseTheSameRulesAfterChanges() {
        withZone("America/Edmonton") {
            let dates = ["2026-01-15", "2026-07-15", "2027-01-15", "2027-07-15"].map {
                ISO8601DateFormatter().date(from: $0 + "T12:00:00Z")!
            }
            for id in ["America/Edmonton", "America/Winnipeg", "America/Vancouver", "Asia/Tokyo", "GMT+0545"] {
                setZone(id)
                HostTimeZone.follow(session: nil)
                let zone = TimeZone(identifier: id)!
                let environment = EnvironmentValues()
                let actual = DateFormatter()
                actual.locale = Locale(identifier: "en_US_POSIX")
                actual.dateFormat = "yyyy-MM-dd HH:mm Z"
                let expected = DateFormatter()
                expected.locale = actual.locale
                expected.timeZone = zone
                expected.dateFormat = actual.dateFormat
                for local in [TimeZone.current, Calendar.current.timeZone, environment.timeZone, environment.calendar.timeZone] {
                    #expect(local == zone)
                }
                for date in dates {
                    #expect(actual.string(from: date) == expected.string(from: date))
                }
            }
        }
    }

    @Test func updatesTexts() {
        withZone("Asia/Tokyo") {
            let size = CGSize(width: 300, height: 600)
            let session = Session(id: 7, measurer: ZoneText(), size: size, pixelRatio: 2, time: 0, phase: .active) {
                ViewGraph(rootView: ZoneView(), backend: $0)
            }
            defer { session.tearDown() }
            @MainActor func texts(_ time: Double) -> Set<String> {
                session.frame(time: time, size: size, pixelRatio: 2)
                return Set(Batch(session.takeBatch() ?? []).texts.values)
            }
            func expected(_ id: String) -> Set<String> {
                var style = Date.FormatStyle(date: .omitted, time: .standard, locale: EnvironmentValues().locale)
                style.timeZone = TimeZone(identifier: id)!
                let formatter = DateFormatter()
                formatter.locale = EnvironmentValues().locale
                formatter.timeZone = style.timeZone
                formatter.timeStyle = .short
                let date = Date(timeIntervalSince1970: 0)
                return [id, "calendar \(id)", style.format(date), formatter.string(from: date)]
            }
            #expect(texts(1) == expected("Asia/Tokyo"))
            setZone("America/Phoenix")
            HostTimeZone.follow(session: session)
            #expect(texts(2) == expected("America/Phoenix"))
        }
    }

    @Test func postsAfterReset() {
        withZone("Etc/UTC") {
            // The observer runs synchronously on the posting thread.
            nonisolated(unsafe) var seen: [String] = []
            let center = NotificationCenter.default
            let token = center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: nil) { _ in
                seen.append(TimeZone.current.identifier)
            }
            defer { center.removeObserver(token) }
            setZone("Asia/Tokyo")
            HostTimeZone.follow(session: nil)
            #expect(seen == ["Asia/Tokyo"])
        }
    }

    @Test func preservesDefaultSetBeforeSetup() {
        withZone("Asia/Tokyo") {
            let choice = TimeZone(identifier: "Europe/Paris")!
            NSTimeZone.default = choice
            var defaults = TimeZoneDefaults()
            defaults.prepare(log: { _ in })
            setZone("America/Edmonton")
            defaults.follow(log: { _ in })
            #expect(TimeZone.current.identifier == "America/Edmonton")
            #expect(NSTimeZone.default == choice)
            #expect(DateFormatter().timeZone == choice)
        }
    }

    @Test func preservesAppDefault() {
        withZone("Etc/UTC") {
            let custom = TimeZone(identifier: "Europe/Paris")!
            NSTimeZone.default = custom
            setZone("Asia/Tokyo")
            HostTimeZone.follow(session: nil)
            #expect(NSTimeZone.default == custom)
            #expect(TimeZone.current.identifier == "Asia/Tokyo")
        }
    }

    @Test func unknownZoneAtLaunch() {
        withZone("Asia/Tokyo") {
            var lines: [String] = []
            HostTimeZone.defaults.install(TimeZone.current, formatterZone: { _ in nil }, log: { lines.append($0) })
            #expect(NSTimeZone.default == TimeZone(secondsFromGMT: 32400))
            #expect(lines.count == 1)
            #expect(lines.first?.contains("Asia/Tokyo") == true)
        }
    }

    @Test func fixedOffsetUntilNextChange() {
        withZone("Etc/UTC") {
            var lines: [String] = []
            setZone("Asia/Tokyo")
            HostTimeZone.follow(session: nil, formatterZone: { _ in nil }, log: { lines.append($0) })
            #expect(TimeZone.current.identifier == "Asia/Tokyo")
            #expect(NSTimeZone.default == TimeZone(secondsFromGMT: 32400))
            #expect(lines.count == 1)
            #expect(lines.first?.contains("DateFormatter") == true)
            setZone("America/Phoenix")
            HostTimeZone.follow(session: nil, formatterZone: { $0 }, log: { lines.append($0) })
            #expect(TimeZone.current.identifier == "America/Phoenix")
            #expect(NSTimeZone.default == TimeZone.current)
            #expect(Calendar.current.timeZone == TimeZone.current)
            #expect(lines.count == 1)
        }
    }

    @Test func disagreementIdentifiesBothRuleSets() {
        let zone = TimeZone.current
        var lines: [String] = []
        HostTimeZone.check(wanted: zone.identifier, systemOffset: zone.secondsFromGMT() - 3600,
                           phoneRules: "2025b", expected: "2026f", loaded: "2026f") { lines.append($0) }
        #expect(lines.count == 1)
        #expect(lines.first?.contains("2025b") == true)
        #expect(lines.first?.contains("2026f") == true)
        #expect(lines.first?.contains("dates are wrong") == false)
        lines.removeAll()
        HostTimeZone.check(wanted: zone.identifier, systemOffset: zone.secondsFromGMT(),
                           phoneRules: "2025b", expected: "2026f", loaded: "2025b") { lines.append($0) }
        #expect(lines.count == 1)
        #expect(lines.first?.contains("expected 2026f") == true)
    }

    @Test func diagnostics() {
        let zone = TimeZone.current
        let offset = zone.secondsFromGMT()
        var lines: [String] = []
        HostTimeZone.check(wanted: "Unknown/Zone", systemOffset: offset + 1) { lines.append($0) }
        #expect(lines.count == 1)
        #expect(lines.first?.contains("Unknown/Zone") == true)
        lines.removeAll()
        HostTimeZone.check(wanted: zone.identifier, systemOffset: offset + 1) { lines.append($0) }
        #expect(lines.count == 1)
        #expect(lines.first?.contains("\(offset) seconds from GMT in Foundation and \(offset + 1) on the phone") == true)
        lines.removeAll()
        HostTimeZone.check(wanted: zone.identifier, systemOffset: offset) { lines.append($0) }
        HostTimeZone.check(wanted: nil, systemOffset: nil) { lines.append($0) }
        #expect(lines.isEmpty)
    }
}
