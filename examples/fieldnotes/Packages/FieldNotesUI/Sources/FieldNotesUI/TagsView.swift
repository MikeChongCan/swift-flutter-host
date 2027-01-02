import FieldNotesCore
import LocalData
import LocalDataUI
import SwiftUI

/// Rename, recolor and delete tags. The list follows the database by itself.
struct TagsView: View {
    let store: FieldNotesStore
    @LiveQuery(FieldNotesCore.Tag.self, "ORDER BY searchText") private var tags: LiveQueryState<FieldNotesCore.Tag>
    @State private var name = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField(localized("New tag"), text: $name)
                        .onSubmit(add)
                        .submitLabel(.done)
                    Button(localized("Add"), action: add)
                        .buttonStyle(.borderless)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            switch tags {
            case .loading:
                ProgressView()
            case .failed(let error):
                Text(error.localizedDescription).foregroundStyle(.red)
            case .value(let tags):
                Section {
                    ForEach(tags) { tag in
                        NavigationLink { TagEditor(store: store, tag: tag) } label: { row(tag) }
                    }
                    .onDelete { offsets in
                        for tag in offsets.map({ tags[$0] }) { Task { await store.delete(tag) } }
                    }
                } footer: {
                    Text(localized("Deleting a tag keeps its entries."))
                }
            }
        }
        .groupedList()
        .navigationTitle(localized("Tags"))
        .inlineTitle()
    }

    private func row(_ tag: FieldNotesCore.Tag) -> some View {
        HStack(spacing: 12) {
            Circle().fill(tag.color.color).frame(width: 14, height: 14)
            Text(tag.name)
            Spacer()
            Text("\(store.tagIDsByEntry.values.count { $0.contains(tag.id) })")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func add() {
        Task { if await store.addTag(named: name) != nil { name = "" } }
    }
}

private struct TagEditor: View {
    let store: FieldNotesStore
    @State private var tag: FieldNotesCore.Tag
    @Environment(\.dismiss) private var dismiss

    init(store: FieldNotesStore, tag: FieldNotesCore.Tag) {
        self.store = store
        _tag = State(initialValue: tag)
    }

    var body: some View {
        Form {
            TextField(localized("Name"), text: $tag.name)
            Section(localized("Color")) {
                FlowLayout {
                    ForEach(TagColor.allCases) { color in
                        Chip(title: color.name, color: color.color, isOn: tag.color == color) { tag.color = color }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(localized("Edit tag"))
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(localized("Save")) { Task { if await store.update(tag) { dismiss() } } }
                    .disabled(tag.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}
