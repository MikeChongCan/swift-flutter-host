import Foundation

public struct TimeDataSource<Value>: Sendable {
    fileprivate enum Key: Hashable, Sendable { case date, starts(Date), ends(Date), duration(Date) }
    fileprivate let key: Key
    let value: @Sendable (Date) -> Value
    fileprivate let deadline: @Sendable (Value) -> Date
}

extension TimeDataSource where Value == Date {
    public static var currentDate: Self { Self(key: .date, value: { $0 }, deadline: { $0 }) }
}

extension TimeDataSource where Value == Range<Date> {
    public static func dateRange(startingAt start: Date) -> Self {
        Self(key: .starts(start), value: { start..<max(start, $0) }, deadline: { $0.upperBound })
    }

    public static func dateRange(endingAt end: Date) -> Self {
        Self(key: .ends(end), value: { min($0, end)..<end }, deadline: { min($0.lowerBound, end) })
    }
}

extension TimeDataSource where Value == Duration {
    public static func durationOffset(to date: Date) -> Self {
        Self(key: .duration(date), value: { .seconds($0.timeIntervalSince(date)) }, deadline: { date.addingTimeInterval($0.systemFormatSeconds) })
    }
}

/// A live text value keeps its format and time source identity so view updates can compare it as usual.
struct LiveFormattedText: Equatable {
    private enum SourceKey: Equatable {
        case date, starts(Date), ends(Date), duration(Date)

        init<Value>(_ key: TimeDataSource<Value>.Key) {
            switch key {
            case .date: self = .date
            case .starts(let start): self = .starts(start)
            case .ends(let end): self = .ends(end)
            case .duration(let origin): self = .duration(origin)
            }
        }
    }

    private let source: SourceKey
    private let format: AnyHashable
    let text: (Date, Locale) -> Text
    let next: (Date, Locale) -> Date?

    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    init<F: DiscreteFormatStyle>(_ source: TimeDataSource<F.FormatInput>, format: F, text makeText: @escaping (F.FormatOutput) -> Text) {
        self.source = SourceKey(source.key)
        self.format = AnyHashable(format)
        text = { date, locale in makeText(format.locale(locale).format(source.value(date))) }
        next = { date, locale in
            if case .ends(let end) = source.key, date >= end { return nil }
            let output = format.locale(locale)
            return output.discreteInput(after: source.value(date)).map(source.deadline)
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.source == rhs.source && lhs.format == rhs.format }
}

extension Text {
    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    public init<F: DiscreteFormatStyle>(_ source: TimeDataSource<F.FormatInput>, format: F) where F.FormatOutput == String {
        storage = .liveFormat(LiveFormattedText(source, format: format) { Text(verbatim: $0) })
    }

    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    public init<F: DiscreteFormatStyle>(_ source: TimeDataSource<F.FormatInput>, format: F) where F.FormatOutput == AttributedString {
        storage = .liveFormat(LiveFormattedText(source, format: format) { Text($0) })
    }
}

extension Text {
    func nextTimeChange(after date: Date, locale: Locale) -> Date? {
        switch storage {
        case .liveFormat(let value): return value.next(date, locale)
        case .date(_, .time), .date(_, .date): return nil
        case .date: return date.addingTimeInterval(1)
        case .timerInterval(let range, let pauseTime, _, _):
            guard pauseTime == nil, date < range.upperBound else { return nil }
            let start = max(date, range.lowerBound)
            let elapsed = start.timeIntervalSince(range.lowerBound)
            return min(range.upperBound, range.lowerBound.addingTimeInterval(elapsed.rounded(.down) + 1))
        case .concatenated(let parts): return parts.compactMap { $0.nextTimeChange(after: date, locale: locale) }.min()
        case .localized(let key, _, _):
            return key.arguments.compactMap { argument -> Date? in
                guard case .text(let value) = argument else { return nil }
                return value.nextTimeChange(after: date, locale: locale)
            }.min()
        default: return nil
        }
    }
}

@MainActor
final class LiveTextClock {
    private weak var tick: Attribute<Date>?
    private var timer: Timer?
    private var next: Date?

    func read(_ text: Text, locale: Locale, subgraph: Subgraph) -> Date? {
        guard text.isTimeDependent else {
            if timer != nil { invalidate() }
            return nil
        }
        let now = Date()
        // A source Attribute registers itself with the subgraph during
        // initialization, so it stays alive until that scope is destroyed.
        let tick = self.tick ?? Attribute(subgraph, value: now)
        self.tick = tick
        _ = tick.value
        let deadline = text.nextTimeChange(after: now, locale: locale)
        if next != deadline {
            invalidate()
            if let deadline, deadline.timeIntervalSince(now) >= -0.000001, deadline.timeIntervalSinceReferenceDate.isFinite {
                // The host drains the main run loop in its timer bridge. This
                // callback only invalidates the date attribute.
                let fireDate = max(deadline, now.addingTimeInterval(1.0 / 120))
                let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.next = nil
                        self?.timer = nil
                        self?.tick?.setValue(Date())
                    }
                }
                self.timer = timer
                next = deadline
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        return now
    }

    func invalidate() {
        next = nil
        timer?.invalidate()
        timer = nil
    }
}
