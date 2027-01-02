import Charts
import FieldNotesCore
import SwiftUI

struct InsightsView: View {
    let store: FieldNotesStore
    let navigator: Navigator
    @State private var choice = Choice.quarter
    @State private var from: Date
    @State private var through: Date
    @State private var statistics: Statistics?

    /// What the picker offers. The dates of a custom range have their own pickers.
    private enum Choice: String, CaseIterable, Identifiable {
        case month, quarter, year, all, custom
        var id: String { rawValue }

        var name: String {
            switch self {
            case .month: localized("30 days")
            case .quarter: localized("90 days")
            case .year: localized("Year")
            case .all: localized("All")
            case .custom: localized("Dates")
            }
        }
    }

    init(store: FieldNotesStore, navigator: Navigator) {
        self.store = store
        self.navigator = navigator
        _through = State(initialValue: store.now)
        _from = State(initialValue: store.calendar.date(byAdding: .month, value: -2, to: store.now) ?? store.now)
    }

    private var range: InsightsRange {
        switch choice {
        case .month: .month
        case .quarter: .quarter
        case .year: .year
        case .all: .all
        case .custom: .custom(from: from, through: through)
        }
    }

    /// Everything that makes the numbers old.
    private struct Request: Equatable {
        let range: InsightsRange
        let revision: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker(localized("Period"), selection: $choice) {
                        ForEach(Choice.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if choice == .custom { dates }
                    if let statistics {
                        if statistics.totals.outings > 0 {
                            content(statistics)
                        } else {
                            ContentUnavailableView(
                                localized("No outings in this time"), systemImage: "chart.bar",
                                description: Text(localized("Choose a longer period or write an entry.")))
                                .padding(.top, 40)
                        }
                    } else {
                        ProgressView().padding(.top, 80)
                    }
                }
                .padding(16)
            }
            .background(Color.pageBackground)
            .navigationTitle(localized("Insights"))
        }
        .task(id: Request(range: range, revision: store.revision)) {
            // The old numbers stay until the new ones are there, so nothing flickers.
            if let new = await store.statistics(for: range), !Task.isCancelled { statistics = new }
        }
    }

    private var dates: some View {
        VStack {
            DatePicker(localized("From"), selection: $from, in: ...store.now, displayedComponents: .date)
            DatePicker(localized("Through"), selection: $through, in: ...store.now, displayedComponents: .date)
        }
        .card()
    }

    @ViewBuilder private func content(_ statistics: Statistics) -> some View {
        KeyFigures(statistics: statistics, units: store.units)
        // One or two bars say no more than the figures above.
        if statistics.series.count > 2 {
            DistanceCard(statistics: statistics, units: store.units)
            ClimbCard(statistics: statistics, units: store.units)
        }
        SharesCard(shares: statistics.shares)
        RecordsCard(records: statistics.records, units: store.units) { navigator.show($0) }
    }
}

private struct KeyFigures: View {
    let statistics: Statistics
    let units: UnitSystem
    @Environment(\.locale) private var locale

    var body: some View {
        let totals = statistics.totals, previous = statistics.previous
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            figure(localized("Outings"), "\(totals.outings)", "figure.walk", Theme.accent,
                   change: previous.flatMap { Totals.change(from: Double($0.outings), to: Double(totals.outings)) })
            figure(localized("Distance"), units.distanceText(totals.distance, locale: locale), "map", Activity.ride.color,
                   change: previous.flatMap { Totals.change(from: $0.distance, to: totals.distance) })
            figure(localized("Elevation gain"), units.elevationText(totals.elevationGain, locale: locale), "arrow.up.right", Activity.run.color,
                   change: previous.flatMap { Totals.change(from: $0.elevationGain, to: totals.elevationGain) })
            figure(localized("Time outside"), durationText(totals.duration), "clock", Activity.wildlife.color,
                   change: previous.flatMap { Totals.change(from: $0.duration, to: totals.duration) })
        }
        HStack(spacing: 12) {
            if statistics.weekStreak > 1 {
                Label(localized("\(statistics.weekStreak) weeks in a row"), systemImage: "calendar")
            }
            Spacer()
            if let rating = statistics.averageRating {
                Label(rating.formatted(.number.precision(.fractionLength(1)).locale(locale)), systemImage: "star")
                    .accessibilityLabel(localized("Average rating"))
                    .accessibilityValue(rating.formatted(.number.precision(.fractionLength(1)).locale(locale)))
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private func figure(_ name: String, _ value: String, _ symbol: String, _ color: Color, change: Double?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Metric(value: value, name: name, systemImage: symbol, color: color)
            if let change {
                Text(localized("\(percent(change)) vs. previous period"))
                    .font(.caption2)
                    .foregroundStyle(change >= 0 ? Theme.accent : Color.secondary)
                    .lineLimit(2)
            }
        }
        .card()
    }

    private func percent(_ change: Double) -> String {
        let text = abs(change).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        return change >= 0 ? "+\(text)" : "−\(text)"
    }
}

/// The first and the last moment of the steps as invisible points. They make the time axis cover whole steps,
/// so the bars at the ends are not cut.
@MainActor private func axisEnds(_ series: [ChartPoint]) -> some ChartContent {
    ForEach([series.first?.start, series.last?.end].compactMap { $0 }, id: \.self) { date in
        PointMark(x: .value(localized("Date"), date), y: .value(localized("Distance"), 0)).opacity(0)
    }
}

private struct DistanceCard: View {
    let statistics: Statistics
    let units: UnitSystem
    @Environment(\.locale) private var locale

    var body: some View {
        let series = statistics.series
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: localized("Distance"), detail: units.distanceSymbol)
            Chart {
                axisEnds(series)
                ForEach(series) { point in
                    BarMark(
                        x: .value(localized("Date"), point.middle),
                        y: .value(localized("Distance"), units.distance(fromMeters: point.totals.distance)),
                        width: .fixed(min(20, 200 / CGFloat(series.count))))
                        .foregroundStyle(Activity.ride.color)
                        .cornerRadius(4)
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 180)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(localized("Distance over time"))
            .accessibilityValue(units.distanceText(statistics.totals.distance, locale: locale))
        }
        .card()
    }
}

private struct ClimbCard: View {
    let statistics: Statistics
    let units: UnitSystem
    @Environment(\.locale) private var locale

    var body: some View {
        let series = statistics.series
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: localized("Elevation gain"), detail: units.elevationSymbol)
            Chart {
                axisEnds(series)
                ForEach(series) { point in
                    let climb = units.elevation(fromMeters: point.totals.elevationGain)
                    AreaMark(x: .value(localized("Date"), point.middle), y: .value(localized("Elevation gain"), climb))
                        .foregroundStyle(Activity.run.color.opacity(0.16))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value(localized("Date"), point.middle), y: .value(localized("Elevation gain"), climb))
                        .foregroundStyle(Activity.run.color)
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 160)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(localized("Elevation gain over time"))
            .accessibilityValue(units.elevationText(statistics.totals.elevationGain, locale: locale))
        }
        .card()
    }
}

private struct CardTitle: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SharesCard: View {
    let shares: [ActivityShare]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: localized("Activities"))
            ForEach(shares) { share in
                VStack(spacing: 6) {
                    HStack {
                        Label(share.activity.name, systemImage: share.activity.symbolName)
                        Spacer()
                        Text(localized("\(share.totals.outings) outings"))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.subheadline)
                    GeometryReader { space in
                        ZStack(alignment: .leading) {
                            Capsule().fill(share.activity.color.opacity(0.15))
                            Capsule().fill(share.activity.color).frame(width: max(8, space.size.width * share.fraction))
                        }
                    }
                    .frame(height: 8)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }
}

private struct RecordsCard: View {
    let records: Records
    let units: UnitSystem
    let open: (UUID) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(title: localized("Highlights"))
            if let entry = records.longest {
                row(localized("Longest"), entry, units.distanceText(entry.distance, locale: locale))
            }
            if let entry = records.highest {
                row(localized("Most climbing"), entry, units.elevationText(entry.elevationGain, locale: locale))
            }
            if let entry = records.bestRated {
                row(localized("Best rated"), entry, localized("\(entry.rating) of 5 stars"))
            }
        }
        .card()
    }

    private func row(_ name: String, _ entry: Entry, _ value: String) -> some View {
        Button { open(entry.id) } label: {
            HStack(spacing: 12) {
                ActivityTile(activity: entry.activity, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Text(entry.title).font(.subheadline).fontWeight(.medium).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(value).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
