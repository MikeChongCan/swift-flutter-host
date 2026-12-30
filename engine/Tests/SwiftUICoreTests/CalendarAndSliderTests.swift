import Foundation
import Observation
import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
@Suite(.serialized)
struct CalendarAndSliderTests {
    @MainActor @Observable fileprivate final class Dates {
        var selected: Set<DateComponents> = []
        var binding: Binding<Set<DateComponents>> { Binding(get: { self.selected }, set: { self.selected = $0 }) }
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!
        return calendar
    }

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2024, month: month, day: day))!
    }

    private func named(_ label: String, host: TestHost) throws -> HeadlessView {
        try #require(host.allViews.first { $0.accessibility?.label == label })
    }

    private func tap(_ label: String, host: TestHost) throws {
        let day = try named(label, host: host)
        let action = try #require(day.node?.actions.primary)
        action()
        host.flush()
    }

    @Test func multipleDatesToggleAndRespectTheExclusiveUpperDay() throws {
        let model = Dates()
        model.selected = [DateComponents(year: 2024, month: 2, day: 27)]
        let host = TestHost(MultiDatePicker("Available days", selection: model.binding, in: date(2, 27)..<date(3, 2))
            .environment(\.calendar, calendar)
            .environment(\.locale, calendar.locale!)
            .environment(\.timeZone, calendar.timeZone), interfaceFamily: .phone)
        let first = try named("Tuesday, February 27, 2024", host: host)
        #expect(first.accessibility?.traits.contains(.isSelected) == true)
        #expect(try named("Monday, February 26, 2024", host: host).accessibility?.isDisabled == true)
        try tap("Thursday, February 29, 2024", host: host)
        #expect(model.selected.count == 2)
        let leap = try #require(model.selected.first { $0.day == 29 })
        #expect(leap.calendar?.identifier == .gregorian && leap.timeZone == calendar.timeZone)

        try tap("Next month", host: host)
        #expect(try named("Saturday, March 2, 2024", host: host).accessibility?.isDisabled == true)
        try tap("Friday, March 1, 2024", host: host)
        #expect(model.selected.count == 3)
        #expect(host.texts.contains("March 2024"))
        try tap("Previous month", host: host)
        try tap("Tuesday, February 27, 2024", host: host)
        #expect(model.selected.count == 2)
        #expect(!model.selected.contains { $0.month == 2 && $0.day == 27 })
        #expect(try named("Tuesday, February 27, 2024", host: host).accessibility?.traits.contains(.isSelected) == false)
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func partialBoundsAndLabelsHiddenRetainTheCalendar() throws {
        let host = TestHost(MultiDatePicker("Dates", selection: .constant([]), in: ..<date(3, 1))
            .labelsHidden()
            .environment(\.calendar, calendar)
            .environment(\.locale, calendar.locale!)
            .environment(\.timeZone, calendar.timeZone), interfaceFamily: .phone)
        #expect(!host.texts.contains("Dates"))
        #expect(host.texts.contains("February 2024"))
        #expect(try named("Next month", host: host).accessibility?.isDisabled == true)
        #expect(try named("Thursday, February 29, 2024", host: host).accessibility?.isDisabled != true)
    }

    @MainActor @Observable fileprivate final class Gain {
        var value: Double = 0.0
        var editing: [Bool] = []
        var binding: Binding<Double> { Binding(get: { self.value }, set: { self.value = $0 }) }
    }

    @Test func tickLabelsMirrorAndTheNeutralPointChangesTheFill() throws {
        let model = Gain()
        func make(_ direction: LayoutDirection) -> TestHost {
            TestHost(Slider(value: model.binding, in: -1.0...1.0, neutralValue: 0.0) {
                Text("Gain")
            } currentValueLabel: {
                Text("Zero")
            } ticks: {
                SliderTickContentForEach([-1.0, 0.0, 1.0], id: \.self) { value in
                    SliderTick(value) { Text(value < 0 ? "Low" : value == 0 ? "Mid" : "High") }
                }
            }
            .frame(width: 260)
            .environment(\.layoutDirection, direction), interfaceFamily: .phone)
        }
        let ltr = make(.leftToRight), rtl = make(.rightToLeft)
        let leftLTR = try #require(ltr.view(withText: "Low")).absoluteFrame
        let rightLTR = try #require(ltr.view(withText: "High")).absoluteFrame
        let leftRTL = try #require(rtl.view(withText: "Low")).absoluteFrame
        let rightRTL = try #require(rtl.view(withText: "High")).absoluteFrame
        #expect(leftLTR.midX < rightLTR.midX && leftRTL.midX > rightRTL.midX)
        #expect(ltr.allViews.filter { $0.frame.size == CGSize(width: 2, height: 4) }.count >= 3)
        #expect(try named("Gain", host: ltr).accessibility?.value == "Zero")
        model.value = 0.5
        ltr.flush()
        let filled = ltr.allViews.first {
            if case .shape = $0.content { return $0.frame.height == 6 && $0.frame.width == 55.75 }
            return false
        }
        #expect(filled != nil)
        #expect(ltr.backend.unsupported.isEmpty && rtl.backend.unsupported.isEmpty)
    }

    @Test func steppedMarksAndAccessibilityRespectEnabledBounds() throws {
        let model = Gain()
        var received: [Double] = []
        let host = TestHost(Slider(value: model.binding, in: 0.0...1.0, step: 0.25, enabledBounds: 0.25...0.5) {
            Text("Gain")
        } tick: { value in
            received.append(value)
            return SliderTick(value)
        } onEditingChanged: { model.editing.append($0) }, interfaceFamily: .phone)
        #expect(received == [0, 0.25, 0.5, 0.75, 1])
        for value in [0.25, 0.5] {
            let spoken = try #require(named("Gain", host: host).accessibility)
            let action = try #require(spoken.actions.first { $0.kind == .adjust(.increment) })
            action.perform()
            host.flush()
            #expect(model.value == value)
        }
        let last = try #require(named("Gain", host: host).accessibility)
        #expect(last.actions.map(\.kind) == [.adjust(.decrement)])
        #expect(model.editing == [true, false, true, false])
    }
}
