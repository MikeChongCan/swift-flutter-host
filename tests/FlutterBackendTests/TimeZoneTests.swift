import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore
#if os(Android)
import Android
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

    #if !os(Windows)
    private func withZone(_ id: String, _ body: () -> Void) {
        let previous = getenv("TZFILE").map { String(cString: $0) }
        let original = NSTimeZone.default
        let previousDefault = HostTimeZone.systemDefault
        defer {
            if let previous { setenv("TZFILE", previous, 1) } else { unsetenv("TZFILE") }
            NSTimeZone.resetSystemTimeZone()
            NSTimeZone.default = original
            HostTimeZone.systemDefault = previousDefault
        }
        setenv("TZFILE", id, 1)
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = TimeZone.current
        HostTimeZone.systemDefault = NSTimeZone.default
        body()
    }

    @Test func followsTwice() {
        withZone("Etc/UTC") {
            for id in ["Asia/Tokyo", "America/Phoenix"] {
                setenv("TZFILE", id, 1)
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
            setenv("TZFILE", "America/Phoenix", 1)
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
            setenv("TZFILE", "Asia/Tokyo", 1)
            HostTimeZone.follow(session: nil)
            #expect(seen == ["Asia/Tokyo"])
        }
    }

    @Test func preservesAppDefault() {
        withZone("Etc/UTC") {
            let custom = TimeZone(identifier: "Europe/Paris")!
            NSTimeZone.default = custom
            setenv("TZFILE", "Asia/Tokyo", 1)
            HostTimeZone.follow(session: nil)
            #expect(NSTimeZone.default == custom)
            #expect(TimeZone.current.identifier == "Asia/Tokyo")
        }
    }

    @Test func unknownZoneAtLaunch() {
        withZone("Asia/Tokyo") {
            var lines: [String] = []
            HostTimeZone.setDefault(TimeZone.current, isKnownToCoreFoundation: { _ in false }, log: { lines.append($0) })
            #expect(NSTimeZone.default == TimeZone(secondsFromGMT: 32400))
            #expect(lines.count == 1)
            #expect(lines.first?.contains("Asia/Tokyo") == true)
        }
    }

    @Test func fixedOffsetUntilNextChange() {
        withZone("Etc/UTC") {
            var lines: [String] = []
            setenv("TZFILE", "Asia/Tokyo", 1)
            HostTimeZone.follow(session: nil, isKnownToCoreFoundation: { _ in false }, log: { lines.append($0) })
            #expect(TimeZone.current.identifier == "Asia/Tokyo")
            #expect(NSTimeZone.default == TimeZone(secondsFromGMT: 32400))
            #expect(lines.count == 1)
            #expect(lines.first?.contains("DateFormatter") == true)
            setenv("TZFILE", "America/Phoenix", 1)
            HostTimeZone.follow(session: nil, isKnownToCoreFoundation: { _ in true }, log: { lines.append($0) })
            #expect(TimeZone.current.identifier == "America/Phoenix")
            #expect(NSTimeZone.default == TimeZone.current)
            #expect(Calendar.current.timeZone == TimeZone.current)
            #expect(lines.count == 1)
        }
    }
    #endif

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
