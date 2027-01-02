import Foundation
import SwiftUI
import TodoCore

struct NewListSheet: View {
    let store: TodoStore
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("List name", text: $name)
                if let error = store.storageError {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("New List")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let count = store.lists.count
                        store.addList(name: name)
                        saving = true
                        Task {
                            await store.flush()
                            saving = false
                            if store.lists.count > count { dismiss() }
                        }
                    }
                    .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
