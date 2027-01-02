import FieldNotesCore
import LocalData
import LocalDataUI
import SwiftUI

struct EntryDetailView: View {
    let store: FieldNotesStore
    let navigator: Navigator
    let id: UUID
    @LiveQuery private var entries: LiveQueryState<Entry>
    @LiveQuery private var photos: LiveQueryState<EntryPhoto>

    init(store: FieldNotesStore, navigator: Navigator, id: UUID) {
        self.store = store
        self.navigator = navigator
        self.id = id
        _entries = LiveQuery(Entry.self, "WHERE id = \(id)")
        _photos = LiveQuery(EntryPhoto.self, "WHERE id = \(id)")
    }

    var body: some View {
        Group {
            switch entries {
            case .loading:
                ProgressView()
            case .failed(let error):
                ContentUnavailableView(
                    localized("The entry did not load"), systemImage: "exclamationmark.triangle", description: Text(error.localizedDescription))
            case .value(let found):
                if let entry = found.first {
                    EntryPage(store: store, navigator: navigator, entry: entry, photo: photo)
                } else {
                    ContentUnavailableView(
                        localized("This entry is gone"), systemImage: "questionmark.folder",
                        description: Text(localized("It was deleted, or the link comes from another journal.")))
                }
            }
        }
        .inlineTitle()
    }

    private var photo: Data? {
        guard case .value(let found) = photos else { return nil }
        return found.first?.data
    }
}

private struct EntryPage: View {
    let store: FieldNotesStore
    let navigator: Navigator
    let entry: Entry
    let photo: Data?
    @State private var asksToDelete = false
    @Environment(\.locale) private var locale

    private var units: UnitSystem { store.units }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                EntryHero(entry: entry, photo: photo, calendar: store.calendar)
                VStack(alignment: .leading, spacing: 16) {
                    heading
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .topLeading)], alignment: .leading, spacing: 16) {
                        ForEach(metrics) { Metric(value: $0.value, name: $0.name, systemImage: $0.symbol, color: entry.activity.color) }
                    }
                    .card()
                    if !entry.notes.isEmpty {
                        Text(entry.notes)
                            .textSelection(.enabled)
                            .card()
                    }
                    if !tags.isEmpty {
                        FlowLayout {
                            ForEach(tags) { TagLabel(tag: $0) }
                        }
                    }
                    Text(localized("Last changed \(entry.updatedAt.dayAndTimeText(locale))"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 32)
        }
        .background(Color.pageBackground)
        .navigationTitle(entry.activity.name)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(localized("Edit")) { Task { await navigator.edit(entry, in: store) } }
                Menu(localized("More"), systemImage: "ellipsis.circle") {
                    ShareLink(item: sharedText) { Label(localized("Share entry"), systemImage: "square.and.arrow.up") }
                    if !entry.isArchived {
                        Button(entry.isPinned ? localized("Unpin") : localized("Pin"), systemImage: entry.isPinned ? "pin.slash" : "pin") {
                            Task { await store.togglePin(entry) }
                        }
                    }
                    Button(entry.isArchived ? localized("Unarchive") : localized("Archive"), systemImage: "archivebox") {
                        Task { await store.toggleArchive(entry) }
                    }
                    Divider()
                    Button(localized("Delete"), systemImage: "trash", role: .destructive) { asksToDelete = true }
                }
            }
        }
        .confirmationDialog(localized("Delete this entry?"), isPresented: $asksToDelete, titleVisibility: .visible) {
            Button(localized("Delete"), role: .destructive) {
                navigator.leave(entry.id)
                Task { await store.delete(entry) }
            }
            Button(localized("Cancel"), role: .cancel) {}
        }
    }

    private var tags: [FieldNotesCore.Tag] { store.tags(of: entry.id) }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.title)
                    .font(.title)
                    .fontWeight(.bold)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if entry.isPinned {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(Theme.star)
                        .accessibilityLabel(localized("Pinned"))
                }
            }
            Text(entry.startedAt.dayAndTimeText(locale))
                .foregroundStyle(.secondary)
            if !entry.place.isEmpty {
                Label(entry.place, systemImage: "mappin.and.ellipse")
                    .foregroundStyle(.secondary)
            }
            if entry.rating > 0 { RatingLabel(rating: entry.rating).font(.body) }
        }
        .font(.subheadline)
    }

    private struct Value: Identifiable {
        let name: String, value: String, symbol: String
        var id: String { name }
    }

    /// Only what was noted. A camp does not show "0 km".
    private var metrics: [Value] {
        var values: [Value] = []
        if entry.distance > 0 {
            values.append(Value(name: localized("Distance"), value: units.distanceText(entry.distance, locale: locale), symbol: "map"))
        }
        if entry.elevationGain > 0 {
            values.append(Value(name: localized("Elevation gain"), value: units.elevationText(entry.elevationGain, locale: locale), symbol: "arrow.up.right"))
        }
        if entry.duration > 0 {
            values.append(Value(name: localized("Time"), value: durationText(entry.duration), symbol: "clock"))
        }
        if let speed = entry.speed {
            values.append(Value(name: localized("Average speed"), value: units.speedText(speed, locale: locale), symbol: "speedometer"))
        }
        values.append(Value(name: localized("Weather"), value: entry.weather.name, symbol: entry.weather.symbolName))
        if let temperature = entry.temperature {
            values.append(Value(name: localized("Temperature"), value: units.temperatureText(temperature, locale: locale), symbol: "thermometer.medium"))
        }
        return values
    }

    private var sharedText: String {
        let contents = JournalContents(entries: [.init(entry: entry, tagIDs: tags.map(\.id))], tags: tags)
        return JournalExport(contents: contents, units: units, labels: .localizedLabels, locale: locale, timeZone: store.calendar.timeZone).markdown()
    }
}

/// The photo, or the entry's own mountains.
private struct EntryHero: View {
    let entry: Entry
    let photo: Data?
    let calendar: Calendar

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image = photo.flatMap(Image.init(photo:)) {
                // The color takes the offered width. A wide photo must not widen the page.
                Color.clear
                    .overlay { image.resizable().scaledToFill() }
                    .clipped()
                    .accessibilityElement()
                    .accessibilityLabel(localized("Photo of \(entry.title)"))
                    .accessibilityAddTraits(.isImage)
            } else {
                RidgelineView(
                    ridgeline: Ridgeline(id: entry.id, startedAt: entry.startedAt, elevationGain: entry.elevationGain, calendar: calendar),
                    color: entry.activity.color)
            }
            ActivityTile(activity: entry.activity, size: 52)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                .padding(16)
        }
        .frame(height: 230)
        .frame(maxWidth: .infinity)
    }
}
