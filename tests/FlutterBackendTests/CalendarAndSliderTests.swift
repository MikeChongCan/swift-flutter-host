import Foundation
import Observation
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
@Observable private final class CalendarAndSliderModel {
    var selected: Set<DateComponents> = []
    var level = 0.5
}

extension SessionTests {
    @Test func multiDatePickerWritesTheBindingThroughFlutterDayActions() throws {
        let zone = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = calendar.date(from: DateComponents(year: 2024, month: 6, day: 12))!
        let end = calendar.date(from: DateComponents(year: 2024, month: 6, day: 14))!
        let model = CalendarAndSliderModel()
        let host = session(MultiDatePicker("Dates", selection: Binding(get: { model.selected }, set: { model.selected = $0 }), in: start..<end)
            .environment(\.calendar, calendar)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.timeZone, zone))
        defer { host.tearDown() }
        let first = frame(host, 100)
        #expect(first.reports.isEmpty)
        let day = try #require(first.spoken.first { $0.value.label == "Wednesday, June 12, 2024" }?.key)
        #expect(first.buttons.contains(day))
        host.handle(.primary, node: day, a: 0)
        let next = frame(host, 101)
        #expect(model.selected.count == 1 && model.selected.first?.day == 12)
        #expect(next.spoken[day]?.added == (AccessibilityTraits.isSelected.rawValue | AccessibilityTraits.isButton.rawValue))
        host.handle(.primary, node: day, a: 0)
        _ = frame(host, 102)
        #expect(model.selected.isEmpty)
    }

    @Test func sliderTicksDrawAndKeepTheExistingFlutterDragPath() throws {
        let model = CalendarAndSliderModel()
        let host = session(Slider(value: Binding(get: { model.level }, set: { model.level = $0 }),
                                  in: 0.0...1.0, enabledBounds: 0.25...0.75) {
            Text("Gain")
        } ticks: {
            SliderTick(0.0, "Low")
            SliderTick(0.5, "Middle")
            SliderTick(1.0, "High")
        }.frame(width: 240))
        defer { host.tearDown() }
        let first = frame(host, 100)
        #expect(first.reports.isEmpty)
        #expect(first.texts.values.contains("Low") && first.texts.values.contains("Middle") && first.texts.values.contains("High"))
        #expect(first.shapes.filter { $0.size == CGSize(width: 2, height: 4) }.count == 3)
        let drag = try #require(first.gestures.first { $0.value == 64 }?.key)
        host.handle(.accessibilityAction, node: drag, a: -10, b: 120, c: 22)
        host.handle(.accessibilityAction, node: drag, a: -11, b: 240, c: 22)
        host.handle(.accessibilityAction, node: drag, a: -12, b: 240, c: 22)
        _ = frame(host, 101)
        #expect(model.level == 0.75)
    }
}
