import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct _PhoneDatePicker<Label: View>: View {
    let selection: Binding<Date>
    let components: DatePickerComponents
    let range: ClosedRange<Date>?
    let label: Label
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.datePickerStyle) private var style
    @Environment(\.labelsHidden) private var labelsHidden
    @Environment(\.isInForm) private var isInForm
    @Environment(\.listContext) private var listContext
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.isEnabled) private var enabled
    @State private var showCalendar = false
    @State private var showTime = false

    var body: some View {
        let picker = _PhoneDateSelection(selection: selection, range: range, calendar: calendar,
                                         locale: locale, timeZone: timeZone)
        let title = MenuItems.title(of: label).0
        Group {
            if style == .graphical && components.contains(.date) {
                VStack(spacing: 8) {
                    if !labelsHidden { label }
                    PhoneCalendar(picker: picker, inline: true)
                    if components.contains(.hourAndMinute) { timeChip(picker, title: title) }
                }
            } else if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    if !labelsHidden { label }
                    chips(picker, title: title)
                }
            } else if isInForm {
                _PhoneControlRow(label: labelsHidden ? nil : label) {
                    chips(picker, title: title)
                }
            } else {
                HStack(spacing: 8) {
                    if !labelsHidden { label }
                    chips(picker, title: title)
                }
            }
        }
        .onChange(of: enabled) {
            if !enabled {
                showCalendar = false
                showTime = false
            }
        }
        ._unsupported(style != .automatic && style != .compact && style != .graphical, "DatePicker: unsupported style on phone")
        ._unsupported(components.isEmpty || components.rawValue & ~3 != 0, "DatePicker: displayedComponents")
    }

    @ViewBuilder private func chips(_ picker: _PhoneDateSelection, title: String) -> some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                if components.contains(.date) { dateChip(picker, title: title) }
                if components.contains(.hourAndMinute) { timeChip(picker, title: title) }
            }
        } else {
            HStack(spacing: DateChipWidths.spacing) {
                if components.contains(.date) { dateChip(picker, title: title) }
                if components.contains(.hourAndMinute) { timeChip(picker, title: title) }
            }
            .modifier(DateChipWidths(components: components))
        }
    }

    private func dateChip(_ picker: _PhoneDateSelection, title: String) -> some View {
        Button { showCalendar = true } label: {
            chip(DateChipLabels.text(picker, "yMMMd"), active: showCalendar)
        }
        .dateButton(label: title.isEmpty ? "Date" : "\(title), Date",
                    value: DateChipLabels.text(picker, "yMMMMEEEEd"))
        .popover(isPresented: $showCalendar) { PhoneCalendar(picker: picker) }
        .modifier(DateChipWidths(components: .date))
    }

    private func timeChip(_ picker: _PhoneDateSelection, title: String) -> some View {
        let time = DateChipLabels.text(picker, "jmm")
        return Button { showTime = true } label: {
            chip(time, active: showTime)
        }
        .dateButton(label: title.isEmpty ? "Time" : "\(title), Time", value: time)
        .popover(isPresented: $showTime) { PhoneTimeChooser(picker: picker) }
        .modifier(DateChipWidths(components: .hourAndMinute))
    }

    private func chip(_ text: String, active: Bool) -> some View {
        let height = components.contains(.hourAndMinute) ? PhoneMetrics.timeHeight : PhoneMetrics.dateHeight
        // The list supplies the rest of the tap target. Opposing vertical
        // paddings around a 44-point minimum cancel in both size and placement.
        let rowHeight = components.contains(.hourAndMinute) ? height : PhoneMetrics.dateLayoutHeight
        return Text(verbatim: text)
            .font(.body)
            .foregroundStyle(active ? Color.accentColor : Color.primary)
            .padding(DateChipWidths.insets)
            .frame(minHeight: height)
            .background(Capsule().fill(Color.primary.opacity(0.065)))
            .frame(minHeight: listContext == nil ? PhoneMetrics.tapHeight : rowHeight)
    }
}

/// Both the control row and the stack of buttons probe minimum width
/// before offering real space. For text only the padding and
/// inter-chip spacing survive that probe. Keep normal sizing and placement
/// for every actual proposal, including a genuinely narrow row.
private struct DateChipWidths: ViewModifier {
    static let spacing: CGFloat = 4
    static let insets = EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
    let components: DatePickerComponents
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let chips = body(inputs)
        let environment = inputs.environment
        let layout = inputs.makeLayoutAttribute { [path = inputs.path, tracer = inputs.tracer] in
            let child = chips.layout.value
            guard environment.value.textRenderer == nil else { return child }
            let count = modifier.value.components.intersection([.date, .hourAndMinute]).rawValue.nonzeroBitCount
            let minimum = CGFloat(count) * insets.horizontal + (count == 2 ? spacing : 0)
            return Computer(minimum: minimum, child: child, path: path, tracer: tracer)
        }
        return _ViewOutputs(layout: layout, preferences: chips.preferences)
    }

    private final class Computer: UnaryLayoutComputer {
        let minimum: CGFloat
        init(minimum: CGFloat, child: LayoutComputer, path: ViewPath, tracer: UpdateTracer) {
            self.minimum = minimum
            super.init(child: child, path: path, tracer: tracer)
        }
        override func leastWidth(height: CGFloat?) -> CGFloat { minimum }
        override func hasSameParameters(as other: LayoutComputer) -> Bool { (other as? Computer)?.minimum == minimum }
    }
}

@MainActor
protocol PhoneCalendarSelection {
    var date: Date { get }
    var calendar: Calendar { get }
    var locale: Locale { get }
    var initialMonth: Date { get }
    var monthReset: PhoneCalendarMonthReset { get }
    func includes(_ interval: DateInterval) -> Bool
    func isSelected(_ day: Date) -> Bool
    func selectionAction(for day: Date) -> (() -> Void)?
}

struct PhoneCalendarMonthReset: Equatable {
    var date: Date?
    var lower: Date?
    var upper: Date?
    var calendar: Calendar
}

// The worker sees only Foundation snapshots. It never reads the view graph.
// A picker opened immediately can build its own formatter without waiting
// for ICU on the worker. Publish only fully initialized, immutable formatters.
final class DateChipFormats: @unchecked Sendable {
    let calendar: Calendar
    let locale: Locale
    private let lock = NSLock()
    private var formats: [String: DateFormatter] = [:]

    init(calendar: Calendar, locale: Locale) {
        self.calendar = calendar
        self.locale = locale
    }

    func prewarm(_ templates: [String]) {
        let date = Date()
        for template in templates {
            guard lock.withLock({ formats[template] == nil }) else { continue }
            let local = phoneDateFormatter(template, calendar: calendar, locale: locale)
            _ = local.string(from: date)
            lock.withLock {
                if formats[template] == nil { formats[template] = local }
            }
        }
    }

    @MainActor func text(_ template: String, date: Date) -> String {
        if let formatter = lock.withLock({ formats[template] }) { return formatter.string(from: date) }
        let formatter = phoneDateFormatter(template, calendar: calendar, locale: locale)
        let text = formatter.string(from: date)
        lock.withLock { formats[template] = formatter }
        return text
    }
}

@MainActor
private enum DateChipLabels {
    static var current: DateChipFormats?

    static func text(_ picker: some PhoneCalendarSelection, _ template: String) -> String {
        if let current, current.locale == picker.locale, current.calendar == picker.calendar {
            return current.text(template, date: picker.date)
        }
        let formats = DateChipFormats(calendar: picker.calendar, locale: picker.locale)
        current = formats
        return formats.text(template, date: picker.date)
    }
}

extension EnvironmentValues {
    /// Prepare the three compact labels once the host has supplied its locale.
    /// An old job only populates its own snapshot after a time zone change.
    @_spi(FlutterBackend) @MainActor
    public func _preparePhoneDateLabels(reset: Bool = false) {
        guard interfaceFamily == .phone else { return }
        let locale = self.locale
        var calendar = self.calendar
        if calendar.locale != locale { calendar.locale = locale }
        if calendar.timeZone != timeZone { calendar.timeZone = timeZone }
        if !reset, let current = DateChipLabels.current, current.locale == locale, current.calendar == calendar { return }
        let formats = DateChipFormats(calendar: calendar, locale: locale)
        DateChipLabels.current = formats
        DispatchQueue.global(qos: .utility).async {
            formats.prewarm(["yMMMd", "yMMMMEEEEd", "jmm"])
        }
    }
}

private func phoneDateFormatter(_ template: String, calendar: Calendar, locale: Locale) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter
}

extension PhoneCalendarSelection {
    // Wheel and calendar callers may mutate this formatter.
    func format(_ template: String) -> DateFormatter {
        phoneDateFormatter(template, calendar: calendar, locale: locale)
    }
}

struct PhoneCalendar<Selection: PhoneCalendarSelection>: View {
    let picker: Selection
    var inline = false
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dismiss) private var dismiss
    @State private var visibleMonth: Date?

    var body: some View {
        Group {
            if inline {
                content
            } else {
                ScrollView(showsIndicators: false) { content }.frame(maxWidth: 299)
            }
        }
        .onChange(of: picker.monthReset) { visibleMonth = nil }
    }

    @ViewBuilder private var content: some View {
        if let month = picker.calendar.dateInterval(of: .month, for: visibleMonth ?? picker.initialMonth) {
            VStack(spacing: 4) {
                monthHeader(month)
                days(month)
            }
        } else {
            Text(verbatim: picker.format("yMMMd").string(from: picker.date))
                ._unsupported(true, "DatePicker: calendar month unavailable")
        }
    }

    private func monthHeader(_ month: DateInterval) -> some View {
        return HStack(spacing: 0) {
            monthButton(month, step: -1)
            Text(verbatim: picker.format("yMMMM").string(from: month.start))
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            monthButton(month, step: 1)
        }
    }

    private func monthButton(_ month: DateInterval, step: Int) -> some View {
        let next = picker.calendar.date(byAdding: .month, value: step, to: month.start)
        let interval = next.flatMap { picker.calendar.dateInterval(of: .month, for: $0) }
        let pointsLeft = (step < 0) == (direction == .leftToRight)
        return Button { visibleMonth = next } label: {
            Text(verbatim: pointsLeft ? "‹" : "›")
                .font(.title)
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
        }
        .disabled(interval.map { !picker.includes($0) } ?? true)
        .dateButton(label: step < 0 ? "Previous month" : "Next month")
    }

    private func days(_ month: DateInterval) -> some View {
        let calendar = picker.calendar
        let weekdays = picker.format("EEE").shortStandaloneWeekdaySymbols ?? []
        let dayNumber = picker.format("d")
        let dayLabel = picker.format("yMMMMEEEEd")
        let first = calendar.firstWeekday
        let leading = (calendar.component(.weekday, from: month.start) - first + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month.start)?.count ?? 0
        let cells = ((leading + count + 6) / 7) * 7
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<7) { column in
                let index = (first - 1 + column) % 7
                if weekdays.indices.contains(index) {
                    Text(verbatim: weekdays[index])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            ForEach(0..<cells, id: \.self) { cell in
                let offset = cell - leading
                if offset >= 0 && offset < count,
                   let day = calendar.date(byAdding: .day, value: offset, to: month.start) {
                    dayButton(day, number: dayNumber.string(from: day), label: dayLabel.string(from: day))
                } else {
                    Color.clear.frame(height: 1)
                }
            }
        }
    }

    private func dayButton(_ day: Date, number: String, label: String) -> some View {
        let selected = picker.isSelected(day)
        let today = picker.calendar.isDateInToday(day)
        let select = picker.selectionAction(for: day)
        return Button {
            select?()
            if !inline { dismiss() }
        } label: {
            Text(verbatim: number)
                .font(.body)
                .fontWeight(today ? .semibold : .regular)
                .foregroundStyle(selected ? Color.white : today ? Color.accentColor : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Circle().fill(selected ? Color.accentColor : Color.clear))
        }
        .disabled(select == nil)
        .dateButton(label: label, selected: selected)
    }
}

private struct PhoneTimeChooser: View {
    let picker: _PhoneDateSelection
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric private var rowHeight: CGFloat = 44

    var body: some View {
        let time = picker.format("jmm").string(from: picker.date)
        VStack(spacing: 8) {
            HStack {
                Text(verbatim: time).font(.headline)
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Text("Done")
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .dateButton(label: "Done")
            }
            HStack(spacing: 8) {
                column(minutes: false)
                column(minutes: true)
            }
            .frame(idealHeight: rowHeight * 5, maxHeight: rowHeight * 5)
        }
        .frame(maxWidth: 280)
    }

    private func column(minutes: Bool) -> some View {
        let count = minutes ? 60 : 24
        let current = picker.calendar.component(minutes ? .minute : .hour, from: picker.date)
        let formatter = picker.format(minutes ? "mm" : "j")
        if minutes { formatter.dateFormat = "mm" }
        let fullTime = picker.format("jmm")
        // Format wall-clock components in a fixed zone so even a disabled
        // hour in a daylight-saving gap has a localized label.
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        fullTime.timeZone = formatter.timeZone
        let clock = picker.calendar.dateComponents([.hour, .minute], from: picker.date)
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { value in
                    let candidate = picker.candidate(on: picker.date, hour: minutes ? nil : value, minute: minutes ? value : nil)
                    let hour = minutes ? clock.hour ?? 0 : value
                    let minute = minutes ? value : candidate.map { picker.calendar.component(.minute, from: $0) } ?? clock.minute ?? 0
                    let displayTime = Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 3600 + minute * 60))
                    let selected = current == value
                    Button {
                        if let candidate { picker.selection.wrappedValue = candidate }
                    } label: {
                        Text(verbatim: formatter.string(from: displayTime))
                            .font(.body)
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                            .frame(maxWidth: .infinity, minHeight: rowHeight)
                            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.primary.opacity(0.08) : .clear))
                    }
                    .disabled(candidate == nil)
                    .dateButton(label: minutes ? "Minute" : "Hour",
                                value: fullTime.string(from: displayTime),
                                selected: selected)
                }
            }
        }
        .defaultScrollAnchor(UnitPoint(x: 0.5, y: CGFloat(current) / CGFloat(count - 1)))
    }
}

/// Keep the press target and its semantics on the entire cell, including the space around the text.
private extension View {
    func dateButton(label: String, value: String? = nil, selected: Bool = false) -> some View {
        buttonStyle(PhoneDateButtonStyle())
            .accessibilityElement()
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(label)
            ._accessibility { $0.value = value }
    }
}

private struct PhoneDateButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
    }

    private struct Content: View {
        @Environment(\.isEnabled) private var enabled
        let configuration: Configuration

        var body: some View {
            configuration.label
                .opacity(enabled ? (configuration.isPressed ? 0.5 : 1) : 0.35)
        }
    }
}

/// The date and time buttons edit the same binding, using the presenter's calendar and zone.
@MainActor
struct _PhoneDateSelection: PhoneCalendarSelection {
    let selection: Binding<Date>
    let range: ClosedRange<Date>?
    let calendar: Calendar
    let locale: Locale

    init(selection: Binding<Date>, range: ClosedRange<Date>?, calendar: Calendar, locale: Locale, timeZone: TimeZone) {
        self.selection = selection
        self.range = range
        self.locale = locale
        var calendar = calendar
        if calendar.locale != locale { calendar.locale = locale }
        if calendar.timeZone != timeZone { calendar.timeZone = timeZone }
        self.calendar = calendar
    }

    var date: Date { selection.wrappedValue }

    /// Changing a range need not change the binding. Start on a selectable
    /// month without writing a new date until a day is chosen.
    var initialMonth: Date {
        let current = date
        guard let range else { return current }
        return min(max(current, range.lowerBound), range.upperBound)
    }

    var monthReset: PhoneCalendarMonthReset {
        PhoneCalendarMonthReset(date: date, lower: range?.lowerBound, upper: range?.upperBound, calendar: calendar)
    }

    func isSelected(_ day: Date) -> Bool { calendar.isDate(day, inSameDayAs: date) }

    func selectionAction(for day: Date) -> (() -> Void)? {
        guard let candidate = candidate(on: day) else { return nil }
        return { selection.wrappedValue = candidate }
    }

    func includes(_ interval: DateInterval) -> Bool {
        guard let range else { return true }
        return interval.start <= range.upperBound && interval.end > range.lowerBound
    }

    /// A range can end partway through a day or minute. Keep the other components where
    /// possible, otherwise use the nearest endpoint. Skip a DST gap by its duration.
    func candidate(on day: Date, hour: Int? = nil, minute: Int? = nil) -> Date? {
        guard let interval = calendar.dateInterval(of: .day, for: day), includes(interval) else { return nil }
        let current = date
        let clock = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: current)
        let requestedHour = hour ?? clock.hour ?? 0
        let requestedMinute = minute ?? clock.minute ?? 0
        // A wall time can name two instants. Reselecting it must preserve the exact one.
        if current >= interval.start, current < interval.end,
           requestedHour == clock.hour, requestedMinute == clock.minute,
           range?.contains(current) != false {
            return current
        }
        let fraction = Double(clock.nanosecond ?? 0) / 1_000_000_000
        let target = DateComponents(hour: requestedHour, minute: requestedMinute, second: clock.second)
        func occurrence(_ policy: Calendar.RepeatedTimePolicy) -> Date? {
            // Search from just before midnight so a gap preserves minutes and seconds
            // instead of rounding to the first valid time after the transition.
            guard let time = calendar.nextDate(after: interval.start.addingTimeInterval(-1), matching: target,
                                               matchingPolicy: .nextTimePreservingSmallerComponents,
                                               repeatedTimePolicy: policy) else { return nil }
            let result = time.addingTimeInterval(fraction)
            guard result >= interval.start && result < interval.end else { return nil }
            let bounded = range.map { min(max(result, $0.lowerBound), $0.upperBound) } ?? result
            if hour != nil || minute != nil {
                let actual = calendar.dateComponents([.hour, .minute], from: bounded)
                guard actual.hour == requestedHour, minute == nil || actual.minute == minute else { return nil }
            }
            return bounded
        }
        // In a repeated hour keep the current offset, unless the range only allows the other one.
        let first = occurrence(.first)
        let last = occurrence(.last)
        let offset = calendar.timeZone.secondsFromGMT(for: current)
        if let last, calendar.timeZone.secondsFromGMT(for: last) == offset { return last }
        return first ?? last
    }
}
