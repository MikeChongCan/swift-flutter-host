import Foundation

/// Formats that describe the interval between a changing time and a fixed date.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
public enum SystemFormatStyle: Sendable {
    public struct DateOffset: DiscreteFormatStyle, Sendable {
        private let anchor: Date
        private let allowedFields: Set<Date.ComponentsFormatStyle.Field>
        private let maxFieldCount: Int
        private let sign: NumberFormatStyleConfiguration.SignDisplayStrategy
        private var locale = Locale.autoupdatingCurrent
        private var calendar = Calendar.autoupdatingCurrent

        public init(to anchor: Date, allowedFields: Set<Date.ComponentsFormatStyle.Field> = [.year, .month, .week, .day, .hour, .minute, .second],
                    maxFieldCount: Int = 2, sign: NumberFormatStyleConfiguration.SignDisplayStrategy = .automatic) {
            self.anchor = anchor
            self.allowedFields = allowedFields
            self.maxFieldCount = max(1, maxFieldCount)
            self.sign = sign
        }

        public func locale(_ locale: Locale) -> Self { var copy = self; copy.locale = locale; return copy }
        public func calendar(_ calendar: Calendar) -> Self { var copy = self; copy.calendar = calendar; return copy }

        public func format(_ input: Date) -> AttributedString {
            let seconds = abs(input.timeIntervalSince(anchor))
            guard seconds.isFinite else { return AttributedString() }
            let text: String
            let pattern: Duration.TimeFormatStyle.Pattern?
            if allowedFields == [.minute, .second], maxFieldCount >= 2 {
                pattern = .minuteSecond(padMinuteToLength: 1)
            } else if allowedFields == [.hour, .minute, .second], maxFieldCount >= 2, seconds >= 3600 {
                pattern = maxFieldCount >= 3 ? .hourMinuteSecond(padHourToLength: 1) : .hourMinute(padHourToLength: 1, roundSeconds: .down)
            } else if allowedFields == [.hour, .minute, .second], maxFieldCount >= 2 {
                pattern = .minuteSecond(padMinuteToLength: 1)
            } else {
                pattern = nil
            }
            if let pattern {
                text = Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: pattern).locale(locale))
            } else {
                #if canImport(ObjectiveC)
                let interval = interval(to: input)
                text = componentStyle(for: interval).format(interval)
                #else
                text = portableComponents(at: input)
                #endif
            }
            let number = IntegerFormatStyle<Int>().locale(locale).grouping(.never)
            let signed: Int = input < anchor ? -1 : input == anchor ? 0 : 1
            let digits = number.format(abs(signed))
            let decorated = number.sign(strategy: sign).format(signed)
            guard let range = decorated.range(of: digits) else { return AttributedString(text) }
            return AttributedString(String(decorated[..<range.lowerBound]) + text + decorated[range.upperBound...])
        }

        private func interval(to input: Date) -> Range<Date> { min(input, anchor)..<max(input, anchor) }

        private func components(in interval: Range<Date>) -> [SystemTimeComponent] {
            let units = SystemTimeUnit.ordered.filter { allowedFields.contains($0.field) }
            let values = calendar.dateComponents(Set(units.map(\.component)), from: interval.lowerBound, to: interval.upperBound)
            let active = units.compactMap { unit -> SystemTimeComponent? in
                guard let value = values.value(for: unit.component), value != 0 else { return nil }
                return SystemTimeComponent(unit: unit, value: value)
            }
            return active.isEmpty ? [SystemTimeComponent(unit: units.last ?? SystemTimeUnit.ordered.last!, value: 0)] : Array(active.prefix(maxFieldCount))
        }

        #if canImport(ObjectiveC)
        private func componentStyle(for interval: Range<Date>) -> Date.ComponentsFormatStyle {
            Date.ComponentsFormatStyle(style: .wide, locale: locale, calendar: calendar, fields: Set(components(in: interval).map(\.unit.field)))
        }
        #endif

        func portableComponents(at input: Date) -> String {
            let strings = components(in: interval(to: input)).map { component -> String in
                if let unit = component.unit.durationUnit {
                    return Duration.seconds(Double(component.value) * component.unit.nominalSeconds)
                        .formatted(.units(allowed: [unit], width: .wide).locale(locale))
                }
                // Duration has no calendar months or years. Their quantities
                // still come from Calendar, including variable month lengths.
                if locale.language.languageCode?.identifier != "en" {
                    UnsupportedNotes.shared.add("SystemFormatStyle.DateOffset: localized month and year unit names are unavailable")
                }
                let label = component.unit.field == .year ? "year" : "month"
                let number = component.value.formatted(.number.locale(locale))
                return "\(number) \(label)\(component.value == 1 ? "" : "s")"
            }
            return strings.formatted(.list(type: .and).locale(locale))
        }

        public func discreteInput(after input: Date) -> Date? { boundary(input, forward: true) }
        public func discreteInput(before input: Date) -> Date? { boundary(input, forward: false) }
        public func input(after input: Date) -> Date? { adjacentDate(input, forward: true) }
        public func input(before input: Date) -> Date? { adjacentDate(input, forward: false) }

        private func boundary(_ input: Date, forward: Bool) -> Date? {
            #if canImport(ObjectiveC)
            let interval = interval(to: input)
            var style = componentStyle(for: interval)
            // A time pattern can change while a unit in it is still zero.
            if allowedFields == [.minute, .second] || allowedFields == [.hour, .minute, .second] {
                let field: Date.ComponentsFormatStyle.Field = maxFieldCount == 2 && input.timeIntervalSince(anchor).magnitude >= 3600 ? .minute : .second
                style = Date.ComponentsFormatStyle(style: .wide, locale: locale, calendar: calendar, fields: [field])
            }
            let positive = input > anchor || (input == anchor && forward)
            style.isPositive = positive
            let value = forward ? style.discreteInput(after: interval) : style.discreteInput(before: interval)
            if let value { return positive ? value.upperBound : value.lowerBound }
            return input != anchor && (input < anchor) == forward ? anchor : nil
            #else
            return portableBoundary(input, forward: forward)
            #endif
        }

        func portableBoundary(_ input: Date, forward: Bool) -> Date? {
            // Reuse the same components as the display. This also handles
            // month ends and DST where subtracting a nominal unit is wrong.
            let offset = input.timeIntervalSince(anchor)
            guard offset.isFinite else { return nil }
            let usesClock = maxFieldCount >= 2 && (allowedFields == [.minute, .second] || allowedFields == [.hour, .minute, .second])
            let initial = components(in: interval(to: input))
            let signed = offset.sign
            func clockBucket(_ seconds: TimeInterval) -> Int64? {
                let scale: TimeInterval = allowedFields.contains(.hour) && maxFieldCount == 2 && seconds.magnitude >= 3600 ? 60 : 1
                return Int64(exactly: (seconds.magnitude / scale).rounded(.down))
            }
            let initialClock = clockBucket(offset)
            func changes(at date: Date) -> Bool {
                let elapsed = date.timeIntervalSince(anchor)
                if signed != elapsed.sign && sign != .never { return true }
                if usesClock {
                    if allowedFields.contains(.hour), (offset.magnitude >= 3600) != (elapsed.magnitude >= 3600) { return true }
                    return clockBucket(elapsed) != initialClock
                }
                return components(in: interval(to: date)) != initial
            }
            let start = input.timeIntervalSinceReferenceDate
            let step = usesClock ? 1 : (SystemTimeUnit.ordered.last { allowedFields.contains($0.field) }?.nominalSeconds ?? 1)
            let towardAnchor = forward ? offset < 0 : offset > 0
            var lower = 0.0, upper = towardAnchor ? min(step, abs(offset)) : step
            func date(_ displacement: TimeInterval) -> Date {
                Date(timeIntervalSinceReferenceDate: start + (forward ? displacement : -displacement))
            }
            for _ in 0..<45 {
                if changes(at: date(upper)) {
                    while upper - lower > 0.000001 {
                        let middle = lower + (upper - lower) / 2
                        if middle == lower || middle == upper { break }
                        if changes(at: date(middle)) { upper = middle } else { lower = middle }
                    }
                    return date(upper)
                }
                lower = upper
                upper *= 2
            }
            return nil
        }
    }

    public struct DateReference: DiscreteFormatStyle, Sendable {
        private let anchor: Date
        private let allowedFields: Set<Date.RelativeFormatStyle.Field>
        private let threshold: Date.RelativeFormatStyle.Field
        private let maxFieldCount: Int
        private var locale = Locale.autoupdatingCurrent
        private var calendar = Calendar.autoupdatingCurrent

        public init(to date: Date, allowedFields: Set<Date.RelativeFormatStyle.Field> = [.year, .month, .day, .hour, .minute],
                    maxFieldCount: Int = 2, thresholdField: Date.RelativeFormatStyle.Field = .day) {
            anchor = date
            self.allowedFields = allowedFields.union([thresholdField])
            threshold = thresholdField
            self.maxFieldCount = max(1, maxFieldCount)
        }

        public func locale(_ locale: Locale) -> Self { var copy = self; copy.locale = locale; return copy }
        public func calendar(_ calendar: Calendar) -> Self { var copy = self; copy.calendar = calendar; return copy }

        private var relative: Date.AnchoredRelativeFormatStyle {
            Date.AnchoredRelativeFormatStyle(anchor: anchor, allowedFields: allowedFields, presentation: .named,
                                             unitsStyle: .wide, locale: locale, calendar: calendar)
        }

        private var cutoff: Range<Date>? {
            let unit: Calendar.Component
            switch threshold {
            case .year: return nil
            case .month: unit = .year
            case .day, .week: unit = .month
            case .hour: unit = .day
            case .minute: unit = .hour
            default: unit = .minute
            }
            guard let start = calendar.date(byAdding: unit, value: -1, to: anchor),
                  let end = calendar.date(byAdding: unit, value: 1, to: anchor), start <= end else { return nil }
            return start..<end
        }

        public func format(_ input: Date) -> AttributedString {
            guard let cutoff, !cutoff.contains(input) else { return AttributedString(relative.format(input)) }
            var absolute = Date.FormatStyle().locale(locale)
            absolute.calendar = calendar
            absolute.timeZone = calendar.timeZone
            var available = maxFieldCount
            if !calendar.isDate(input, equalTo: anchor, toGranularity: .year), allowedFields.contains(.year) {
                absolute = absolute.year()
                available -= 1
            }
            if available > 0, allowedFields.contains(.month) { absolute = absolute.month(.wide); available -= 1 }
            if available > 0, allowedFields.contains(.day) { absolute = absolute.day(); available -= 1 }
            if available > 0, allowedFields.contains(.hour) { absolute = absolute.hour(); available -= 1 }
            if available > 0, allowedFields.contains(.minute) { absolute = absolute.minute() }
            return AttributedString(absolute.format(anchor))
        }

        public func discreteInput(after input: Date) -> Date? { boundary(input, forward: true) }
        public func discreteInput(before input: Date) -> Date? { boundary(input, forward: false) }
        public func input(after input: Date) -> Date? { adjacentDate(input, forward: true) }
        public func input(before input: Date) -> Date? { adjacentDate(input, forward: false) }

        private func boundary(_ input: Date, forward: Bool) -> Date? {
            let next = forward ? relative.discreteInput(after: input) : relative.discreteInput(before: input)
            guard let cutoff else { return next }
            if cutoff.contains(input) {
                let end = forward ? cutoff.upperBound : adjacentDate(cutoff.lowerBound, forward: false)
                guard let end else { return next }
                return forward ? min(next ?? end, end) : max(next ?? end, end)
            }
            let year = calendar.dateInterval(of: .year, for: anchor)
            if forward {
                let possibilities = [cutoff.lowerBound, year?.start, year?.end].compactMap { $0 }.filter { $0 > input }
                return possibilities.min()
            }
            let possibilities = [cutoff.upperBound, year?.start, year?.end].compactMap { $0 }.filter { $0 <= input }
            return possibilities.max().flatMap { adjacentDate($0, forward: false) }
        }
    }

    public struct Timer: DiscreteFormatStyle, Sendable {
        private let interval: Range<Date>
        private let countsDown: Bool
        private var display: SystemClockDisplay

        public init(countingDownIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) {
            self.init(interval, countsDown: true, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision)
        }

        public init(countingUpIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) {
            self.init(interval, countsDown: false, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision)
        }

        private init(_ interval: Range<Date>, countsDown: Bool, showsHours: Bool, maxFieldCount: Int, maxPrecision: Duration) {
            self.interval = interval
            self.countsDown = countsDown
            display = SystemClockDisplay(showsHours: showsHours, maxFieldCount: maxFieldCount, precision: maxPrecision, isStopwatch: false)
        }

        public func locale(_ locale: Locale) -> Self { var copy = self; copy.display.locale = locale; return copy }

        public func format(_ input: Date) -> AttributedString {
            let date = min(max(input, interval.lowerBound), interval.upperBound)
            let seconds = countsDown ? interval.upperBound.timeIntervalSince(date) : date.timeIntervalSince(interval.lowerBound)
            return display.format(seconds, rounding: countsDown ? .up : .down)
        }

        public func discreteInput(after input: Date) -> Date? { boundary(input, forward: true) }
        public func discreteInput(before input: Date) -> Date? { boundary(input, forward: false) }
        public func input(after input: Date) -> Date? { adjacentDate(input, forward: true) }
        public func input(before input: Date) -> Date? { adjacentDate(input, forward: false) }

        private func boundary(_ input: Date, forward: Bool) -> Date? {
            guard !interval.isEmpty, forward ? input < interval.upperBound : input > interval.lowerBound else { return nil }
            let anchor = countsDown ? interval.upperBound : interval.lowerBound
            let current = min(max(input, interval.lowerBound), interval.upperBound)
            let raw = display.boundary(current, anchor: anchor, forward: forward)
            if forward { return min(raw, interval.upperBound) }
            return max(raw, interval.lowerBound)
        }
    }

    public struct Stopwatch: DiscreteFormatStyle, Sendable {
        private let startDate: Date
        private var display: SystemClockDisplay

        public init(startingAt startDate: Date, showsHours: Bool = true, maxFieldCount: Int = 4, maxPrecision: Duration = .milliseconds(10)) {
            self.startDate = startDate
            display = SystemClockDisplay(showsHours: showsHours, maxFieldCount: maxFieldCount, precision: maxPrecision, isStopwatch: true)
        }

        public func locale(_ locale: Locale) -> Self { var copy = self; copy.display.locale = locale; return copy }
        public func format(_ input: Date) -> AttributedString { display.format(max(0, input.timeIntervalSince(startDate)), rounding: .down) }
        public func discreteInput(after input: Date) -> Date? { display.boundary(max(startDate, input), anchor: startDate, forward: true) }
        public func discreteInput(before input: Date) -> Date? { input > startDate ? max(startDate, display.boundary(input, anchor: startDate, forward: false)) : nil }
        public func input(after input: Date) -> Date? { adjacentDate(input, forward: true) }
        public func input(before input: Date) -> Date? { adjacentDate(input, forward: false) }
    }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
private struct SystemTimeUnit: Equatable, Sendable {
    let field: Date.ComponentsFormatStyle.Field
    let component: Calendar.Component
    static let ordered = [Self(field: .year, component: .year), Self(field: .month, component: .month), Self(field: .week, component: .weekOfYear),
                          Self(field: .day, component: .day), Self(field: .hour, component: .hour), Self(field: .minute, component: .minute),
                          Self(field: .second, component: .second)]

    var durationUnit: Duration.UnitsFormatStyle.Unit? {
        switch component {
        case .weekOfYear: .weeks
        case .day: .days
        case .hour: .hours
        case .minute: .minutes
        case .second: .seconds
        default: nil
        }
    }

    var nominalSeconds: TimeInterval {
        switch component {
        case .year: 31_536_000
        case .month: 2_592_000
        case .weekOfYear: 604_800
        case .day: 86_400
        case .hour: 3600
        case .minute: 60
        default: 1
        }
    }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
private struct SystemTimeComponent: Equatable {
    let unit: SystemTimeUnit
    let value: Int
}

private struct SystemClockDisplay: Hashable, Codable, Sendable {
    let showsHours: Bool
    let maxFieldCount: Int
    let precision: Duration
    let isStopwatch: Bool
    var locale = Locale.autoupdatingCurrent

    private var step: TimeInterval { max(0.000001, precision.systemFormatSeconds > 0 ? precision.systemFormatSeconds : 1) }

    private func resolution(at seconds: TimeInterval) -> TimeInterval {
        let hours = showsHours && seconds >= 3600
        let fields = hours ? 3 : 2
        if maxFieldCount < fields { return max(step, maxFieldCount < fields - 1 ? 3600 : 60) }
        if maxFieldCount == fields { return max(step, 1) }
        return step
    }

    func format(_ seconds: TimeInterval, rounding: FloatingPointRoundingRule) -> AttributedString {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int64.max) else { return AttributedString() }
        let interval = resolution(at: seconds)
        let scaled = seconds / interval
        let snapped = abs(scaled - scaled.rounded()) < 0.00001 ? scaled.rounded() : scaled.rounded(rounding)
        let value = snapped * interval
        let hours = showsHours && value >= 3600
        if interval >= 60 && !(hours && maxFieldCount > 1 && interval < 3600) {
            let unit: Duration.UnitsFormatStyle.Unit = hours ? .hours : .minutes
            return AttributedString(Duration.seconds(value).formatted(.units(allowed: [unit], width: .wide).locale(locale)))
        }
        let pad = isStopwatch ? 2 : 1
        var digits = 0, decimal = interval
        while digits < 6 && abs(decimal - decimal.rounded()) > 0.000001 {
            digits += 1
            decimal *= 10
        }
        let pattern: Duration.TimeFormatStyle.Pattern
        if hours && interval >= 60 { pattern = .hourMinute(padHourToLength: pad, roundSeconds: .down) }
        else if hours { pattern = .hourMinuteSecond(padHourToLength: pad, fractionalSecondsLength: digits) }
        else { pattern = .minuteSecond(padMinuteToLength: pad, fractionalSecondsLength: digits) }
        return AttributedString(Duration.seconds(value).formatted(.time(pattern: pattern).locale(locale)))
    }

    func boundary(_ input: Date, anchor: Date, forward: Bool) -> Date {
        let elapsed = input.timeIntervalSince(anchor), interval = resolution(at: abs(elapsed))
        guard elapsed.isFinite else { return input }
        let index = elapsed / interval
        let nearest = index.rounded()
        let stable = abs(index - nearest) < 0.00001 ? nearest : index
        let next = forward ? stable.rounded(.down) + 1 : stable.rounded(.up) - 1
        let candidate = anchor.addingTimeInterval(next * interval)
        if forward ? candidate > input : candidate < input { return candidate }
        // Foundation Date can round an exact display boundary back to the
        // current input, particularly at fractional precision near Date.now.
        return anchor.addingTimeInterval((next + (forward ? 1 : -1)) * interval)
    }
}

private func adjacentDate(_ date: Date, forward: Bool) -> Date? {
    let time = date.timeIntervalSinceReferenceDate
    let next = forward ? time.nextUp : time.nextDown
    return next.isFinite ? Date(timeIntervalSinceReferenceDate: next) : nil
}

extension Duration {
    var systemFormatSeconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
extension FormatStyle where Self == SystemFormatStyle.DateOffset {
    public static func offset(to date: Date, allowedFields: Set<Date.ComponentsFormatStyle.Field> = [.year, .month, .week, .day, .hour, .minute, .second],
                              maxFieldCount: Int = 2, sign: NumberFormatStyleConfiguration.SignDisplayStrategy = .automatic) -> Self {
        Self(to: date, allowedFields: allowedFields, maxFieldCount: maxFieldCount, sign: sign)
    }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
extension FormatStyle where Self == SystemFormatStyle.DateReference {
    public static func reference(to date: Date, allowedFields: Set<Date.RelativeFormatStyle.Field> = [.year, .month, .day, .hour, .minute],
                                 maxFieldCount: Int = 2, thresholdField: Date.RelativeFormatStyle.Field = .day) -> Self {
        Self(to: date, allowedFields: allowedFields, maxFieldCount: maxFieldCount, thresholdField: thresholdField)
    }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
extension FormatStyle where Self == SystemFormatStyle.Timer {
    public static func timer(countingDownIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) -> Self {
        Self(countingDownIn: interval, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision)
    }
    public static func timer(countingUpIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) -> Self {
        Self(countingUpIn: interval, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision)
    }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
extension FormatStyle where Self == SystemFormatStyle.Stopwatch {
    public static func stopwatch(startingAt date: Date, showsHours: Bool = true, maxFieldCount: Int = 4, maxPrecision: Duration = .milliseconds(10)) -> Self {
        Self(startingAt: date, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision)
    }
}
