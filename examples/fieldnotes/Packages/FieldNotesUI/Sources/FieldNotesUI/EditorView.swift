import FieldNotesCore
import PhotosUI
import SwiftUI

/// Start blocking Save in the picker binding, before the asynchronous task starts.
struct PhotoSelection<Item> {
    var item: Item? {
        didSet {
            requestID = item.map { _ in UUID() }
            failure = nil
        }
    }
    private(set) var requestID: UUID?
    var failure: String?

    var isLoading: Bool { requestID != nil }

    mutating func finish(_ id: UUID) -> Bool {
        guard requestID == id else { return false }
        requestID = nil
        return !Task.isCancelled
    }
}

struct EditorView: View {
    let store: FieldNotesStore
    private let initial: EntryDraft
    @State private var draft: EntryDraft
    @State private var distanceText = ""
    @State private var isDistanceValid = true
    @State private var isSaving = false
    @State private var selection = PhotoSelection<PhotosPickerItem>()
    @State private var asksToDiscard = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    init(store: FieldNotesStore, draft: EntryDraft) {
        self.store = store
        initial = draft
        _draft = State(initialValue: draft)
    }

    private var problems: Set<EntryDraft.Problem> { draft.problems(now: store.now) }
    private var canSave: Bool { problems.isEmpty && isDistanceValid && !isSaving && !selection.isLoading }
    private var hasChanges: Bool { draft.differs(from: initial) || !isDistanceValid }

    var body: some View {
        NavigationStack {
            Form {
                basics
                measures
                conditions
                Section(localized("Rating")) {
                    RatingControl(rating: $draft.rating)
                }
                TagSection(store: store, selection: $draft.tagIDs)
                Section(localized("Notes")) {
                    TextEditor(text: $draft.notes)
                        .frame(minHeight: 140)
                        .accessibilityLabel(localized("Notes"))
                }
                PhotoSection(store: store, draft: $draft, selection: $selection)
                    .disabled(isSaving)
            }
            .formStyle(.grouped)
            .navigationTitle(draft.isNew ? localized("New entry") : localized("Edit entry"))
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("Cancel")) { if hasChanges { asksToDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("Save")) { save() }
                        .disabled(!canSave)
                }
            }
            .confirmationDialog(localized("Discard your changes?"), isPresented: $asksToDiscard, titleVisibility: .visible) {
                Button(localized("Discard"), role: .destructive) { dismiss() }
                Button(localized("Keep editing"), role: .cancel) {}
            }
        }
        .tint(Theme.accent)
        .interactiveDismissDisabled(hasChanges)
        .problemAlert(store)
        .preferredColorScheme(store.preferences.appearance.colorScheme)
        .onAppear { distanceText = store.units.distanceField(draft.distance, locale: locale) }
        .task(id: selection.requestID) { [id = selection.requestID, item = selection.item] in
            guard let id, let item else { return }
            do {
                let data = try await item.loadTransferable(type: Data.self)
                guard selection.finish(id) else { return }
                guard let data, Image(photo: data) != nil else {
                    selection.failure = localized("This picture has a format that cannot be shown here.")
                    return
                }
                guard data.count <= EntryPhoto.maximumBytes else {
                    selection.failure = localized("This picture is too large for the journal.")
                    return
                }
                draft.photo = .replace(data)
            } catch {
                guard selection.finish(id) else { return }
                selection.failure = error.localizedDescription
            }
        }
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        Task {
            // A failure keeps the editor open with every word in it.
            if await store.save(draft) { dismiss() }
            isSaving = false
        }
    }

    // MARK: Sections

    private var basics: some View {
        Section {
            TextField(localized("Title"), text: $draft.title)
                .font(.headline)
            TextField(localized("Place"), text: $draft.place)
            Picker(localized("Activity"), selection: $draft.activity) {
                ForEach(Activity.allCases) { activity in
                    Label(activity.name, systemImage: activity.symbolName).tag(activity)
                }
            }
            DatePicker(localized("Start"), selection: $draft.startedAt, in: ...store.now)
        } footer: {
            if problems.contains(.missingTitle) { Text(localized("An entry needs a title.")) }
            if problems.contains(.startsInFuture) { Text(localized("The start is in the future.")) }
        }
    }

    private var measures: some View {
        Section {
            Stepper(value: $draft.duration, in: 0...7 * 86_400, step: 300) {
                LabeledContent(localized("Time"), value: durationText(draft.duration))
            }
            HStack {
                Text(localized("Distance"))
                Spacer()
                TextField("0", text: $distanceText)
                    .multilineTextAlignment(.trailing)
                    .decimalKeyboard()
                    .frame(maxWidth: 120)
                    .accessibilityLabel(localized("Distance"))
                Text(store.units.distanceSymbol)
                    .foregroundStyle(.secondary)
            }
            .onChange(of: distanceText) { _, text in
                // The unchanged text of an old entry is rounded. It must not round the stored distance.
                guard text != store.units.distanceField(draft.distance, locale: locale) else { return isDistanceValid = true }
                let meters = store.units.meters(fromField: text, locale: locale)
                isDistanceValid = meters != nil
                if let meters { draft.distance = meters }
            }
            VStack(alignment: .leading) {
                LabeledContent(localized("Elevation gain"), value: store.units.elevationText(draft.elevationGain, locale: locale))
                Slider(value: elevation, in: 0...store.units.elevationLimit, step: store.units.elevationStep)
                    .accessibilityLabel(localized("Elevation gain"))
                    .accessibilityValue(store.units.elevationText(draft.elevationGain, locale: locale))
            }
        } header: {
            Text(localized("Measures"))
        } footer: {
            if !isDistanceValid { Text(localized("The distance is not a number.")) }
        }
    }

    /// The slider works in the user's units, the draft in meters.
    private var elevation: Binding<Double> {
        Binding {
            min(store.units.elevation(fromMeters: draft.elevationGain), store.units.elevationLimit)
        } set: {
            draft.elevationGain = store.units.meters(fromElevation: $0)
        }
    }

    private var conditions: some View {
        Section(localized("Conditions")) {
            Picker(localized("Weather"), selection: $draft.weather) {
                ForEach(Weather.allCases) { weather in
                    Label(weather.name, systemImage: weather.symbolName).tag(weather)
                }
            }
            Toggle(localized("Temperature"), isOn: Binding {
                draft.temperature != nil
            } set: {
                draft.temperature = $0 ? initial.temperature ?? 10 : nil
            })
            if let celsius = draft.temperature {
                Stepper(value: temperature(celsius), in: -60...140, step: 1) {
                    Text(store.units.temperatureText(celsius, locale: locale)).monospacedDigit()
                }
                .accessibilityLabel(localized("Temperature"))
            }
        }
    }

    private func temperature(_ celsius: Double) -> Binding<Double> {
        Binding {
            store.units.temperature(fromCelsius: celsius).rounded()
        } set: {
            draft.temperature = store.units.celsius(fromTemperature: $0)
        }
    }
}

private struct TagSection: View {
    let store: FieldNotesStore
    @Binding var selection: Set<UUID>
    @State private var name = ""

    var body: some View {
        Section(localized("Tags")) {
            if !store.tags.isEmpty {
                FlowLayout {
                    ForEach(store.tags) { tag in
                        Chip(title: tag.name, color: tag.color.color, isOn: selection.contains(tag.id)) {
                            if selection.remove(tag.id) == nil { selection.insert(tag.id) }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            HStack {
                TextField(localized("New tag"), text: $name)
                    .onSubmit(add)
                    .submitLabel(.done)
                Button(localized("Add"), action: add)
                    .buttonStyle(.borderless)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func add() {
        Task {
            guard let tag = await store.addTag(named: name) else { return }
            selection.insert(tag.id)
            name = ""
        }
    }
}

private struct PhotoSection: View {
    let store: FieldNotesStore
    @Binding var draft: EntryDraft
    @Binding var selection: PhotoSelection<PhotosPickerItem>
    @State private var stored: Data?
    @State private var storedFailure: String?

    /// What the entry will show after saving.
    private var photo: Data? {
        switch draft.photo {
        case .keep: stored
        case .remove: nil
        case .replace(let data): data
        }
    }

    var body: some View {
        let pickTitle = photo == nil ? localized("Add a photo") : localized("Choose another photo")
        Section {
            if let image = photo.flatMap(Image.init(photo:)) {
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel(localized("Photo"))
            }
            PhotosPicker(selection: $selection.item, matching: .images, preferredItemEncoding: .compatible) {
                Label(pickTitle, systemImage: "photo.on.rectangle")
            }
            if photo != nil {
                Button(localized("Remove photo"), systemImage: "trash", role: .destructive) {
                    selection.item = nil
                    draft.photo = stored == nil ? .keep : .remove
                }
            }
        } header: {
            Text(localized("Photo"))
        } footer: {
            if let failure = selection.failure ?? storedFailure { Text(failure) }
        }
        .task {
            guard !draft.isNew else { return }
            do { stored = try await store.repository.photo(of: draft.entryID) } catch { storedFailure = error.localizedDescription }
        }
    }
}
