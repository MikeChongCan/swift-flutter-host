import FieldNotesCore
import SwiftUI

struct JournalView: View {
    @Bindable var store: FieldNotesStore
    @Bindable var navigator: Navigator
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationStack(path: $navigator.path) {
            List {
                if showsChips {
                    ActivityChips(filter: $store.filter)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(store.sections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            JournalRowLink(store: store, navigator: navigator, row: row)
                        }
                    } header: {
                        SectionHeader(section: section, units: store.units)
                    }
                }
            }
            .groupedList()
            .overlay { emptyState }
            .refreshable { await store.refresh() }
            .safeAreaInset(edge: .bottom) {
                if let deleted = store.deleted { UndoBar(store: store, title: deleted.entry.title) }
            }
            .animation(.default, value: store.deleted)
            .navigationTitle(store.filter.showsArchive ? localized("Archive") : localized("Field Notes"))
            .searchable(text: $store.filter.search, prompt: Text(localized("Titles, places, notes, tags")))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    JournalMenu(store: store)
                    Button(localized("New entry"), systemImage: "plus") { navigator.draft = store.newDraft() }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                EntryDetailView(store: store, navigator: navigator, id: id)
            }
        }
    }

    /// A journal without entries needs no filters. A filter that hides everything needs them most.
    private var showsChips: Bool { !store.rows.isEmpty || store.filter.isNarrowing }

    @ViewBuilder private var emptyState: some View {
        if !store.isLoaded {
            ProgressView()
        } else if store.rows.isEmpty {
            if store.filter.activeCount > 0 {
                ContentUnavailableView {
                    Label(localized("Nothing matches"), systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text(localized("No entry fits all of these filters."))
                } actions: {
                    Button(localized("Clear filters")) { store.filter.clear() }
                }
            } else if store.filter.isNarrowing {
                ContentUnavailableView.search(text: store.filter.search)
            } else if store.filter.showsArchive {
                ContentUnavailableView(
                    localized("The archive is empty"), systemImage: "archivebox",
                    description: Text(localized("Swipe an entry to archive it. It still counts in Insights.")))
            } else {
                ContentUnavailableView {
                    Label(localized("Your first page"), systemImage: "book")
                } description: {
                    Text(localized("Note where you went, how it was and what you saw."))
                } actions: {
                    Button(localized("Write the first entry")) { navigator.draft = store.newDraft() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

private struct ActivityChips: View {
    @Binding var filter: JournalFilter

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Activity.allCases) { activity in
                    Chip(
                        title: activity.name, systemImage: activity.symbolName, color: activity.color,
                        isOn: filter.activities.contains(activity)
                    ) { filter.toggle(activity) }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
}

/// Everything that is not worth a chip: tags, rating, photo, order and the archive.
private struct JournalMenu: View {
    @Bindable var store: FieldNotesStore

    var body: some View {
        Menu {
            Picker(localized("Sort"), selection: $store.filter.order) {
                ForEach(JournalFilter.Order.allCases) { Text($0.name).tag($0) }
            }
            Menu(localized("Tags"), systemImage: "tag") {
                ForEach(store.tags) { tag in
                    Toggle(tag.name, isOn: Binding {
                        store.filter.tagIDs.contains(tag.id)
                    } set: { _ in
                        store.filter.toggle(tag: tag.id)
                    })
                }
            }
            .disabled(store.tags.isEmpty)
            Picker(localized("Rating"), selection: $store.filter.minimumRating) {
                Text(localized("Any rating")).tag(0)
                Text(localized("3 stars and more")).tag(3)
                Text(localized("4 stars and more")).tag(4)
                Text(localized("5 stars")).tag(5)
            }
            Toggle(localized("With photo"), systemImage: "photo", isOn: $store.filter.onlyWithPhoto)
            if store.filter.activeCount > 0 {
                Button(localized("Clear filters"), systemImage: "xmark.circle") { store.filter.clear() }
            }
            Divider()
            Toggle(localized("Show archive"), systemImage: "archivebox", isOn: $store.filter.showsArchive)
        } label: {
            Label(
                localized("Filter and sort"),
                systemImage: store.filter.activeCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityValue(store.filter.activeCount > 0 ? localized("\(store.filter.activeCount) filters on") : "")
    }
}

private struct SectionHeader: View {
    let section: JournalSection
    let units: UnitSystem
    @Environment(\.locale) private var locale

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if section.distance > 0 {
                Text(units.distanceText(section.distance, locale: locale)).monospacedDigit()
            }
        }
        .textCase(nil)
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var title: String {
        switch section.kind {
        case .pinned: localized("Pinned")
        case .month(let start): start.monthText(locale)
        case .ranked: localized("All entries")
        }
    }
}

/// A row with everything that a swipe, a long press or a tap can do to it.
private struct JournalRowLink: View {
    let store: FieldNotesStore
    let navigator: Navigator
    let row: JournalRow

    var body: some View {
        NavigationLink(value: row.id) {
            JournalRowView(row: row, tags: store.tags(of: row.id), units: store.units)
        }
        .swipeActions(edge: .leading) {
            if !row.entry.isArchived { pin.tint(Theme.star) }
        }
        .swipeActions(edge: .trailing) {
            delete
            archive.tint(Color.indigo)
        }
        .contextMenu {
            Button(localized("Edit"), systemImage: "pencil") { Task { await navigator.edit(row.entry, in: store) } }
            if !row.entry.isArchived { pin }
            archive
            Divider()
            delete
        }
    }

    private var pin: some View {
        Button(row.entry.isPinned ? localized("Unpin") : localized("Pin"), systemImage: row.entry.isPinned ? "pin.slash" : "pin") {
            Task { await store.togglePin(row.entry) }
        }
    }

    private var archive: some View {
        Button(row.entry.isArchived ? localized("Unarchive") : localized("Archive"), systemImage: "archivebox") {
            Task { await store.toggleArchive(row.entry) }
        }
    }

    /// No question here: the bar below offers to undo.
    private var delete: some View {
        Button(localized("Delete"), systemImage: "trash", role: .destructive) {
            Task { await store.delete(row.entry) }
        }
    }
}

private struct JournalRowView: View {
    let row: JournalRow
    let tags: [FieldNotesCore.Tag]
    let units: UnitSystem
    @Environment(\.locale) private var locale

    private var entry: Entry { row.entry }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ActivityTile(activity: entry.activity)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(entry.title)
                        .font(.headline)
                        .lineLimit(2)
                    if row.hasPhoto {
                        Image(systemName: "photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(localized("With photo"))
                    }
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !measures.isEmpty {
                    Text(measures)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if entry.rating > 0 || !tags.isEmpty {
                    HStack(spacing: 6) {
                        if entry.rating > 0 { RatingLabel(rating: entry.rating) }
                        // Two fit beside the stars. The entry itself shows them all.
                        ForEach(tags.prefix(2)) { TagLabel(tag: $0) }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let day = entry.startedAt.dayText(locale)
        return entry.place.isEmpty ? day : "\(day) · \(entry.place)"
    }

    private var measures: String {
        var parts: [String] = []
        if entry.distance > 0 { parts.append(units.distanceText(entry.distance, locale: locale)) }
        if entry.elevationGain > 0 { parts.append("↑ \(units.elevationText(entry.elevationGain, locale: locale))") }
        if entry.duration > 0 { parts.append(durationText(entry.duration)) }
        return parts.joined(separator: "  ·  ")
    }
}

private struct UndoBar: View {
    let store: FieldNotesStore
    let title: String

    var body: some View {
        HStack {
            Text(localized("“\(title)” deleted"))
                .lineLimit(1)
            Spacer()
            Button(localized("Undo")) { Task { await store.undoDelete() } }
                .fontWeight(.semibold)
                .foregroundStyle(Theme.accent)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        // A second delete starts the time again.
        .task(id: store.deleted?.entry.id) {
            do {
                try await Task.sleep(for: .seconds(8))
                store.dismissUndo()
            } catch {
                // Cancelled: the bar is gone or shows another entry.
            }
        }
    }
}
