import Foundation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct SystemFormatStyleTests {
    let locale = Locale(identifier: "en_US")
    let zero = Date(timeIntervalSinceReferenceDate: 0)

    @Test @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    func boundedTimersCountBothWaysAndStopAtTheirBounds() {
        let interval = zero..<zero.addingTimeInterval(750)
        let up = SystemFormatStyle.Timer(countingUpIn: interval).locale(locale)
        let down = SystemFormatStyle.Timer(countingDownIn: interval).locale(locale)
        #expect(String(up.format(zero.addingTimeInterval(-10)).characters) == "0:00")
        #expect(String(up.format(zero.addingTimeInterval(90.4)).characters) == "1:30")
        #expect(String(down.format(zero.addingTimeInterval(90.4)).characters) == "11:00")
        #expect(String(down.format(interval.upperBound.addingTimeInterval(10)).characters) == "0:00")
        #expect(up.discreteInput(after: interval.upperBound) == nil)
        #expect(down.discreteInput(after: zero.addingTimeInterval(90.4)) == zero.addingTimeInterval(91))
        #expect(up.discreteInput(before: zero.addingTimeInterval(90.4)) == zero.addingTimeInterval(90))
    }

    @Test @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    func stopwatchPrecisionAndElapsedOffsetsUseTheirOwnBoundaries() {
        let stopwatch = SystemFormatStyle.Stopwatch(startingAt: zero).locale(locale)
        #expect(String(stopwatch.format(zero.addingTimeInterval(3.429)).characters) == "00:03.42")
        #expect(String(stopwatch.format(zero.addingTimeInterval(-3)).characters) == "00:00.00")
        #expect(stopwatch.discreteInput(after: zero.addingTimeInterval(3.429)) == zero.addingTimeInterval(3.43))
        let offset = SystemFormatStyle.DateOffset(to: zero, allowedFields: [.minute, .second]).locale(locale)
        #expect(String(offset.format(zero.addingTimeInterval(125.8)).characters) == "2:05")
        let unsigned = SystemFormatStyle.DateOffset(to: zero, allowedFields: [.minute, .second], sign: .never).locale(locale)
        #expect(String(unsigned.format(zero.addingTimeInterval(-126)).characters) == "2:06")
        let twoUnits = SystemFormatStyle.DateOffset(to: zero, maxFieldCount: 2).locale(locale)
        let text = String(twoUnits.format(zero.addingTimeInterval(5663)).characters)
        #expect(text.contains("1 hour") && text.contains("34 minutes") && !text.contains("seconds"))
    }

    @Test @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    func dateReferenceSwitchesFromRelativeToCalendarFields() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let anchor = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 3, hour: 12)))
        let comparison = try #require(calendar.date(from: DateComponents(year: 2024, month: 6, day: 3)))
        let format = SystemFormatStyle.DateReference(to: anchor).calendar(calendar).locale(locale)
        #expect(String(format.format(anchor.addingTimeInterval(-300)).characters) == "in 5 minutes")
        let absolute = String(format.format(comparison).characters)
        #expect(absolute.contains("June") && absolute.contains("2026"))
    }

    @Test @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    func portableComponentsAdvanceAtTheCalendarMonthBoundary() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let january = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31)))
        let february = try #require(calendar.date(byAdding: .month, value: 1, to: january))
        let offset = SystemFormatStyle.DateOffset(to: january, allowedFields: [.month]).calendar(calendar).locale(locale)
        #expect(offset.portableComponents(at: february) == "1 month")
        let before = february.addingTimeInterval(-3600)
        #expect(offset.portableComponents(at: before) == "0 months")
        let change = try #require(offset.portableBoundary(before, forward: true))
        #expect(abs(change.timeIntervalSince(february)) < 0.00001)
    }

    @Test @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    func textUsesLiveTimeAndThenKeepsTheTerminalValue() throws {
        let start = Date().addingTimeInterval(0.15)
        let end = start.addingTimeInterval(0.25)
        let text = Text(.currentDate, format: .timer(countingUpIn: start..<end, maxPrecision: .milliseconds(10)))
        let host = TestHost((Text(verbatim: "Elapsed ") + text).environment(\.locale, locale))
        let initial = try #require(host.texts.first)
        let deadline = end.addingTimeInterval(0.15)
        // A one-shot formatter timer can leave this headless run loop with no
        // sources until the graph is flushed. Keep the loop open to the end.
        let keepAlive = Timer(fire: deadline, interval: 0, repeats: false) { _ in }
        RunLoop.main.add(keepAlive, forMode: .default)
        defer { keepAlive.invalidate() }
        repeat {
            _ = RunLoop.main.run(mode: .default, before: deadline)
            host.flush()
        } while Date() < end
        #expect(host.texts.first != initial)
        #expect(host.texts.first == "Elapsed 0:00.25")
        #expect(text.nextTimeChange(after: end, locale: locale) == nil)
    }
}
