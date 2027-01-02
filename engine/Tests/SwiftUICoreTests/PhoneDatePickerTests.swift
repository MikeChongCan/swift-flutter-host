import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PhoneDatePickerTests {
    @MainActor @Observable
    final class Model {
        var date: Date
        init(_ date: Date) { self.date = date }
        var binding: Binding<Date> { Binding(get: { self.date }, set: { self.date = $0 }) }
    }

    private let locale = Locale(identifier: "en_US")
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func date(_ month: Int, _ day: Int, _ hour: Int = 13, _ minute: Int = 15,
                      zone: TimeZone? = nil) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone ?? utc
        return calendar.date(from: DateComponents(year: 2024, month: month, day: day,
                                                  hour: hour, minute: minute, second: 21))!
    }

    private func phone<V: View>(_ view: V) -> TestHost {
        TestHost(view.environment(\.locale, locale)
            .environment(\.calendar, Calendar(identifier: .gregorian))
            .environment(\.timeZone, utc),
            size: CGSize(width: 390, height: 740), interfaceFamily: .phone)
    }

    private func time(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = locale
        format.timeZone = utc
        format.setLocalizedDateFormatFromTemplate("jmm")
        return format.string(from: date)
    }

    private func button(_ host: TestHost, _ label: String, value: String? = nil) throws -> HeadlessView {
        let button = try #require(host.allViews.first {
            $0.accessibility?.label == label && (value == nil || $0.accessibility?.value == value)
        })
        #expect(button.accessibility?.traits.contains(.isButton) == true)
        return button
    }

    private func tap(_ host: TestHost, _ label: String, value: String? = nil) throws {
        let target = try button(host, label, value: value)
        let action = try #require(target.node?.actions.primary)
        action()
        host.flush()
        host.advance(by: 1)
    }

    @Test func concurrentPrewarmingAndImmediateChipReadsAgree() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let formats = DateChipFormats(calendar: calendar, locale: locale)
        let instant = date(1, 31)
        let templates = ["yMMMd", "yMMMMEEEEd", "jmm"]
        let expected = templates.map { template in
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = utc
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: instant)
        }
        // One template is already cached when the workers start.
        #expect(formats.text("jmm", date: instant) == expected.last)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { formats.prewarm(templates) } }
            for _ in 0..<8 {
                #expect(templates.map { formats.text($0, date: instant) } == expected)
                await Task.yield()
            }
        }
        #expect(templates.map { formats.text($0, date: instant) } == expected)
    }

    @Test func dateOnlyInsideSheetPreservesTimeAndHonorsRange() throws {
        let model = Model(date(1, 31))
        let lower = date(1, 31, 9)
        let upper = date(2, 29, 10)
        let host = phone(Text("Editor").sheet(isPresented: .constant(true)) {
            Form {
                DatePicker("Due", selection: model.binding, in: lower...upper, displayedComponents: .date)
                    .datePickerStyle(.compact)
            }
        })
        host.flush()
        #expect(!host.allViews.contains { $0.accessibility?.label == "Due, Time" })
        try tap(host, "Due, Date")
        let selected = try button(host, "Wednesday, January 31, 2024")
        #expect(selected.accessibility?.traits.contains(.isSelected) == true)
        let previous = try button(host, "Previous month")
        #expect(previous.accessibility?.isDisabled == true)
        try tap(host, "Next month")
        let next = try button(host, "Next month")
        #expect(next.accessibility?.isDisabled == true)
        try tap(host, "Thursday, February 1, 2024")
        #expect(model.date == date(2, 1))
        try tap(host, "Due, Date")
        try tap(host, "Thursday, February 29, 2024")
        #expect(model.date == upper)
        #expect(host.graph.presentations?.entries.value.count == 1)
    }

    @Test func timeOnlyUsesLocalClockAndLimitsMinutes() throws {
        let model = Model(date(2, 29))
        let host = phone(DatePicker("Due", selection: model.binding,
                                    in: date(2, 29, 13, 10)...date(2, 29, 14, 30),
                                    displayedComponents: .hourAndMinute).labelsHidden())
        #expect(!host.texts.contains("Due"))
        #expect(!host.allViews.contains { $0.accessibility?.label == "Due, Date" })
        try tap(host, "Due, Time")
        let initial = try button(host, "Hour", value: time(model.date))
        #expect(initial.accessibility?.traits.contains(.isSelected) == true)
        try tap(host, "Hour", value: time(date(2, 29, 14, 15)))
        #expect(model.date == date(2, 29, 14, 15))
        try tap(host, "Minute", value: time(date(2, 29, 14, 30)))
        #expect(model.date == date(2, 29, 14, 30))
        let invalid = try button(host, "Minute", value: time(date(2, 29, 14, 31)))
        #expect(invalid.accessibility?.isDisabled == true)
        try tap(host, "Minute", value: time(date(2, 29, 14, 31)))
        #expect(model.date == date(2, 29, 14, 30))
        try tap(host, "Done")
        #expect(host.graph.presentations?.top == nil)
    }

    @Test func bothChipsFollowLayoutDirectionAndLargeText() throws {
        let picker = DatePicker("Due", selection: .constant(date(3, 4)))
        let ltr = phone(picker)
        let rtl = phone(picker.environment(\.layoutDirection, .rightToLeft))
        let dateLTR = try button(ltr, "Due, Date")
        let timeLTR = try button(ltr, "Due, Time")
        let dateRTL = try button(rtl, "Due, Date")
        let timeRTL = try button(rtl, "Due, Time")
        #expect(dateLTR.absoluteFrame.maxX <= timeLTR.absoluteFrame.minX)
        #expect(timeRTL.absoluteFrame.maxX <= dateRTL.absoluteFrame.minX)
        try tap(rtl, "Due, Date")
        let monday = try button(rtl, "Monday, March 4, 2024")
        let tuesday = try button(rtl, "Tuesday, March 5, 2024")
        #expect(monday.absoluteFrame.minX > tuesday.absoluteFrame.minX)

        let large = phone(picker.dynamicTypeSize(.accessibility3))
        let largeDate = try button(large, "Due, Date")
        let largeTime = try button(large, "Due, Time")
        #expect(largeDate.absoluteFrame.maxY <= largeTime.absoluteFrame.minY)
        #expect(largeDate.frame.height > dateLTR.frame.height)
    }

    @Test func darkModeAndDisabledState() throws {
        let picker = DatePicker("Due", selection: .constant(date(3, 4)))
        let light = phone(picker)
        let dark = phone(picker.environment(\.colorScheme, .dark).disabled(true))
        let a = try button(light, "Due, Date")
        let b = try button(dark, "Due, Date")
        func fill(_ chip: HeadlessView) -> Color.Resolved? {
            chip.allDescendants.compactMap { if case .shape(let shape) = $0.content { shape.fill } else { nil } }.first
        }
        #expect(fill(a) != fill(b))
        #expect(b.accessibility?.isDisabled == true)
        try tap(dark, "Due, Date")
        try tap(dark, "Due, Time")
        #expect(dark.graph.presentations?.top == nil)
    }

    @Test func timeZoneCalendarAndLocaleReachTheChips() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        let picker = DatePicker("Due", selection: .constant(date(3, 4, 19)))
        let host = TestHost(picker.environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(\.calendar, Calendar(identifier: .buddhist))
            .environment(\.timeZone, zone), interfaceFamily: .phone)
        let day = try button(host, "Due, Date")
        let time = try button(host, "Due, Time")
        #expect(day.accessibility?.value?.contains("5 mars 2567") == true)
        #expect(time.accessibility?.value == "04:15")
    }

    @Test func compactLabelsFollowAChangeOfTimeZoneOnly() throws {
        let picker = DatePicker("Due", selection: .constant(date(3, 4, 19)))
        let host = TestHost(picker.environment(\.locale, Locale(identifier: "en_GB"))
            .environment(\.calendar, Calendar(identifier: .gregorian)), interfaceFamily: .phone)
        let east = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        for (zone, day, time) in [(utc, "4 March", "19:15"), (east, "5 March", "04:15"), (utc, "4 March", "19:15")] {
            host.graph.setEnvironment { $0.timeZone = zone }
            host.flush()
            let dayChip = try button(host, "Due, Date")
            let clock = try button(host, "Due, Time")
            #expect(dayChip.accessibility?.value?.contains(day) == true)
            #expect(clock.accessibility?.value == time)
        }
    }

    @Test func daylightSavingGapAndRepeatedHour() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let model = Model(date(3, 9, 2, 30, zone: zone))
        let picker = _PhoneDateSelection(selection: model.binding, range: nil,
                                         calendar: Calendar(identifier: .gregorian), locale: locale, timeZone: zone)
        let transition = date(3, 10, 3, 30, zone: zone)
        #expect(picker.candidate(on: transition) == transition)
        model.date = transition
        #expect(picker.candidate(on: transition, hour: 2) == nil)
        model.date = date(11, 4, 1, 30, zone: zone)
        let secondOccurrence = date(11, 3, 6, 30)
        #expect(picker.candidate(on: secondOccurrence) == secondOccurrence)
        for instant in [date(11, 3, 5, 30), secondOccurrence] {
            model.date = instant.addingTimeInterval(0.125)
            #expect(picker.candidate(on: instant) == model.date)
            #expect(picker.candidate(on: instant, hour: 1, minute: 30) == model.date)
        }
    }

    @Test func graphicalSelectionStaysInsideTheSheetAndCanChangeAgain() throws {
        let model = Model(date(1, 31))
        let host = phone(Text("Editor").sheet(isPresented: .constant(true)) {
            Form {
                DatePicker("Due", selection: model.binding, in: date(1, 1)...date(2, 29))
                    .datePickerStyle(.graphical)
            }
        })
        host.flush()
        #expect(!host.backend.unsupported.contains { $0.contains("DatePicker") })
        #expect(!host.allViews.contains { $0.accessibility?.label == "Due, Date" })
        _ = try button(host, "Due, Time")
        try tap(host, "Next month")
        try tap(host, "Thursday, February 1, 2024")
        #expect(model.date == date(2, 1))
        try tap(host, "Thursday, February 29, 2024")
        #expect(model.date == date(2, 29))
        #expect(host.graph.presentations?.entries.value.count == 1)
    }

    @Test func desktopKeepsNativeControl() {
        let picker = DatePicker("Due", selection: .constant(date(1, 1))).datePickerStyle(.graphical)
        let desktop = TestHost(picker)
        #expect(desktop.allViews.contains {
            if case .datePicker(let control) = $0.content { control.style == .graphical } else { false }
        })
    }
}
