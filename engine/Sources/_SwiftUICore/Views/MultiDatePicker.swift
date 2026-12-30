import Foundation

/// A calendar whose selected days are bound to a set of date components.
public struct MultiDatePicker<Label: View>: View {
    let selection: Binding<Set<DateComponents>>
    let label: Label
    private var bounds = MultiDateBounds()
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.labelsHidden) private var labelsHidden

    public init(selection: Binding<Set<DateComponents>>, @ViewBuilder label: () -> Label) {
        self.selection = selection
        self.label = label()
    }

    public init(selection: Binding<Set<DateComponents>>, in bounds: Range<Date>, @ViewBuilder label: () -> Label) {
        self.init(selection: selection, label: label)
        self.bounds = MultiDateBounds(lower: bounds.lowerBound, upper: bounds.upperBound)
    }

    public init(selection: Binding<Set<DateComponents>>, in bounds: PartialRangeFrom<Date>, @ViewBuilder label: () -> Label) {
        self.init(selection: selection, label: label)
        self.bounds = MultiDateBounds(lower: bounds.lowerBound)
    }

    public init(selection: Binding<Set<DateComponents>>, in bounds: PartialRangeUpTo<Date>, @ViewBuilder label: () -> Label) {
        self.init(selection: selection, label: label)
        self.bounds = MultiDateBounds(upper: bounds.upperBound)
    }

    public var body: some View {
        let picker = MultiDateSelection(selection: selection, bounds: bounds, calendar: calendar,
                                        locale: locale, timeZone: timeZone)
        VStack(spacing: 8) {
            if !labelsHidden { label }
            PhoneCalendar(picker: picker, inline: true)
        }
        .accessibilityElement(children: .contain)
        ._named(after: label)
    }
}

extension MultiDatePicker where Label == Text {
    public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>) {
        self.init(selection: selection) { Text(titleKey) }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>) {
        self.init(selection: selection) { Text(title) }
    }

    public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>, in bounds: Range<Date>) {
        self.init(selection: selection, in: bounds) { Text(titleKey) }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>, in bounds: Range<Date>) {
        self.init(selection: selection, in: bounds) { Text(title) }
    }

    public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeFrom<Date>) {
        self.init(selection: selection, in: bounds) { Text(titleKey) }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeFrom<Date>) {
        self.init(selection: selection, in: bounds) { Text(title) }
    }

    public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeUpTo<Date>) {
        self.init(selection: selection, in: bounds) { Text(titleKey) }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeUpTo<Date>) {
        self.init(selection: selection, in: bounds) { Text(title) }
    }
}

private struct MultiDateBounds {
    var lower: Date?
    var upper: Date?

    var isEmpty: Bool {
        if let lower, let upper { return lower >= upper }
        return false
    }

    func intersects(_ interval: DateInterval) -> Bool {
        guard !isEmpty else { return false }
        return (lower.map { interval.end > $0 } ?? true) && (upper.map { interval.start < $0 } ?? true)
    }

    func nearestDate(to date: Date) -> Date {
        if let lower, date < lower { return lower }
        if let upper, date >= upper { return upper.addingTimeInterval(-0.001) }
        return date
    }
}

private struct MultiDateSelection: PhoneCalendarSelection {
    let selection: Binding<Set<DateComponents>>
    let bounds: MultiDateBounds
    let calendar: Calendar
    let locale: Locale
    let selectedDays: Set<Date>
    let date: Date

    init(selection: Binding<Set<DateComponents>>, bounds: MultiDateBounds, calendar: Calendar,
         locale: Locale, timeZone: TimeZone) {
        self.selection = selection
        self.bounds = bounds
        self.locale = locale
        var calendar = calendar
        calendar.locale = locale
        calendar.timeZone = timeZone
        self.calendar = calendar
        let days = Set(selection.wrappedValue.compactMap { Self.startOfDay($0, in: calendar) })
        selectedDays = days
        date = days.sorted().first {
            calendar.dateInterval(of: .day, for: $0).map(bounds.intersects) ?? false
        } ?? Date()
    }

    var initialMonth: Date { bounds.nearestDate(to: date) }

    var monthReset: PhoneCalendarMonthReset {
        PhoneCalendarMonthReset(date: nil, lower: bounds.lower, upper: bounds.upper, calendar: calendar)
    }

    func includes(_ interval: DateInterval) -> Bool { bounds.intersects(interval) }
    func isSelected(_ day: Date) -> Bool { selectedDays.contains(calendar.startOfDay(for: day)) }

    func selectionAction(for day: Date) -> (() -> Void)? {
        guard let interval = calendar.dateInterval(of: .day, for: day), includes(interval) else { return nil }
        return {
            var current = selection.wrappedValue
            let matches = current.filter { Self.startOfDay($0, in: calendar) == interval.start }
            if matches.isEmpty {
                current.insert(calendar.dateComponents([.calendar, .timeZone, .era, .year, .month, .day], from: interval.start))
            } else {
                current.subtract(matches)
            }
            selection.wrappedValue = current
        }
    }

    private static func startOfDay(_ components: DateComponents, in calendar: Calendar) -> Date? {
        guard components.year != nil, components.month != nil, components.day != nil else { return nil }
        var source = components.calendar ?? calendar
        source.timeZone = components.timeZone ?? source.timeZone
        var day = DateComponents(era: components.era, year: components.year, month: components.month, day: components.day)
        day.isLeapMonth = components.isLeapMonth
        guard day.isValidDate(in: source), let date = source.date(from: day) else { return nil }
        return calendar.startOfDay(for: date)
    }
}
