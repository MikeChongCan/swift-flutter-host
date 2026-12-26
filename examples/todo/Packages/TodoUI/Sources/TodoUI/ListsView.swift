import SwiftUI
import TodoCore

struct ListsView: View {
    let store: TodoStore
    @State private var addingList = false
    @State private var showingSettings = false
    @State private var deletingList: TodoList?

    var body: some View {
        List {
            if let error = store.storageError {
                Text(error).foregroundStyle(.red)
            }
            ForEach(store.lists) { list in
                NavigationLink(value: list) {
                    HStack {
                        Image(systemName: "list.bullet").foregroundStyle(.blue)
                        Text(list.name)
                        Spacer()
                        Text("\(store.openCount(in: list.id))").foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                if let index = offsets.first { deletingList = store.lists[index] }
            }
        }
        .overlay {
            if store.lists.isEmpty && store.storageError == nil {
                ContentUnavailableView {
                    Label("No Lists", systemImage: "list.bullet")
                } description: {
                    Text("Add a list to organize your tasks.")
                } actions: {
                    Button("Add List") { addingList = true }
                }
            }
        }
        .navigationTitle("Lists")
        .navigationDestination(for: TodoList.self) { list in
            TaskListView(store: store, list: list)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { showingSettings = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add List", systemImage: "plus") { addingList = true }
            }
        }
        .sheet(isPresented: $addingList) { NewListSheet(store: store) }
        .sheet(isPresented: $showingSettings) { SettingsView(store: store) }
        .alert("Delete List?", isPresented: Binding(
            get: { deletingList != nil },
            set: { if !$0 { deletingList = nil } }
        ), presenting: deletingList) { list in
            Button("Delete", role: .destructive) { store.deleteList(id: list.id) }
            Button("Cancel", role: .cancel) {}
        } message: { list in
            Text("This will delete “\(list.name)” and all its tasks.")
        }
    }
}
