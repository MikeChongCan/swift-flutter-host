import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct WheelDatePickerStyle: DatePickerStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        WheelDatePicker(configuration: configuration)
    }
}

extension DatePickerStyle where Self == WheelDatePickerStyle {
    public static var wheel: Self { Self() }
}

private struct WheelDatePicker: View {
    let configuration: DatePickerStyleConfiguration
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var zone
    @Environment(\.locale) private var locale
    @Environment(\.labelsHidden) private var labelsHidden
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let picker = _PhoneDateSelection(selection: configuration.$selection, range: configuration.range,
                                         calendar: calendar, locale: locale, timeZone: zone)
        let date = configuration.displayedComponents.contains(.date)
        let time = configuration.displayedComponents.contains(.hourAndMinute)
        return VStack(spacing: 8) {
            if !labelsHidden { configuration.label }
            if date {
                HStack(spacing: 4) {
                    ForEach(components, id: \.self) { component in
                        column(component, picker: picker)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            if time {
                HStack(spacing: 4) {
                    if direction == .rightToLeft { column(.minute, picker: picker) }
                    column(.hour, picker: picker)
                    if direction == .leftToRight { column(.minute, picker: picker) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        ._named(after: configuration.label)
        ._unsupported(!date && !time, "DatePicker: displayedComponents")
    }

    private var components: [Calendar.Component] {
        // The date formatter places day, month and year in the order used by
        // the selected locale. Quoted literals do not name date fields.
        let order = DateFormatter.dateFormat(fromTemplate: "yMMMd", options: 0, locale: locale) ?? "MMMdyyyy"
        var found: [Calendar.Component] = [], quoted = false
        for character in order {
            if character == "'" { quoted.toggle(); continue }
            guard !quoted else { continue }
            let component: Calendar.Component? = switch character {
            case "y", "Y", "u": .year
            case "L", "M": .month
            case "d": .day
            default: nil
            }
            if let component, !found.contains(component) { found.append(component) }
        }
        let result: [Calendar.Component] = found.count == 3 ? found : [.month, .day, .year]
        return direction == .rightToLeft ? Array(result.reversed()) : result
    }

    private func column(_ component: Calendar.Component, picker: _PhoneDateSelection) -> some View {
        let calendar = picker.calendar
        let date = picker.initialMonth
        let current = calendar.component(component, from: date)
        let options: [WheelDateOption]
        let title: String
        switch component {
        case .year, .month, .day:
            let values: [Int]
            let template: String
            switch component {
            case .year:
                title = "Year"
                template = "y"
                values = Array(max(1, current - 100)...max(1, current + 100))
            case .month:
                title = "Month"
                template = "MMM"
                values = calendar.range(of: .month, in: .year, for: date).map(Array.init) ?? []
            default:
                title = "Day"
                template = "d"
                values = calendar.range(of: .day, in: .month, for: date).map(Array.init) ?? []
            }
            let format = picker.format(template)
            options = values.compactMap { value in
                guard let day = calendar.date(byAdding: component, value: value - current, to: date) else { return nil }
                return WheelDateOption(value: value, name: format.string(from: day), date: picker.candidate(on: day))
            }
        case .hour:
            title = "Hour"
            let formatter = picker.format("j")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            options = (0..<24).map { hour in
                let name = formatter.string(from: Date(timeIntervalSinceReferenceDate: Double(hour) * 3600))
                return WheelDateOption(value: hour, name: name, date: picker.candidate(on: date, hour: hour))
            }
        default:
            title = "Minute"
            let formatter = picker.format("mm")
            formatter.dateFormat = "mm"
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            options = (0..<60).map { minute in
                let name = formatter.string(from: Date(timeIntervalSinceReferenceDate: Double(minute) * 60))
                return WheelDateOption(value: minute, name: name, date: picker.candidate(on: date, minute: minute))
            }
        }
        return WheelDateColumn(title: title, options: options, current: current) { picker.selection.wrappedValue = $0 }
    }
}

private struct WheelDateOption {
    let value: Int
    let name: String
    let date: Date?
}

private struct WheelDateColumn: View {
    let title: String
    let options: [WheelDateOption]
    let current: Int
    let select: (Date) -> Void

    @ScaledMetric private var rowHeight: CGFloat = 44
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var userMoved = false

    var body: some View {
        let index = options.firstIndex { $0.value == current } ?? 0
        let anchor = UnitPoint(x: 0.5, y: CGFloat(index) / CGFloat(max(1, options.count - 1)))
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 0) {
                Color.clear.frame(height: rowHeight * 2)
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    let selected = option.value == current
                    Button {
                        if let date = option.date { select(date) }
                    } label: {
                        Text(verbatim: option.name)
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                            .fontWeight(selected ? .semibold : .regular)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: rowHeight)
                    }
                    .buttonStyle(.plain)
                    .disabled(option.date == nil)
                    .accessibilityElement()
                    .accessibilityLabel("\(title), \(option.name)")
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                }
                Color.clear.frame(height: rowHeight * 2)
            }
        }
        .frame(height: rowHeight * 5)
        .defaultScrollAnchor(anchor)
        .scrollPosition($position)
        .onChange(of: current, initial: true) { _, _ in position.scrollTo(y: CGFloat(index) * rowHeight) }
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, new in offset = new }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { userMoved = true }
            guard phase == .idle, userMoved else { return }
            userMoved = false
            let nearest = Int((offset / rowHeight).rounded())
            if let index = options.indices.filter({ options[$0].date != nil }).min(by: {
                abs($0 - nearest) < abs($1 - nearest)
            }), let date = options[index].date {
                select(date)
                position.scrollTo(y: CGFloat(index) * rowHeight)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.separator)
                .frame(height: rowHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
